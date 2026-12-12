#!/usr/bin/env bash
#
# Shared settings and helpers for the scripts in this folder.
# Don't run it directly. The other scripts source it.

# The constants here are used by the scripts that source this file.
# shellcheck disable=SC2034

set -euo pipefail

# Git Bash rewrites arguments like /var/www into C:/Program Files/Git/var/www
# before docker.exe or kubectl.exe sees them. This turns that off.
export MSYS_NO_PATHCONV=1

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly ROOT_DIR
cd "${ROOT_DIR}"

# You can override these, e.g.: CLUSTER_NAME=shop ./scripts/setup.sh
readonly CLUSTER_NAME="${CLUSTER_NAME:-laravel-local}"
readonly PHP_VERSION="${PHP_VERSION:-8.4}"
readonly LARAVEL_VERSION="${LARAVEL_VERSION:-}" # empty means latest

# These names are also used in k8s/. Change both places together.
readonly NAMESPACE="laravel"
readonly APP_IMAGE="laravel-app:local"
readonly NGINX_IMAGE="laravel-nginx:local"
readonly BASE_IMAGE="laravel-base:local"
readonly APP_URL="http://localhost:8080" # the port comes from kind/cluster.yaml
readonly KUBE_CONTEXT="kind-${CLUSTER_NAME}"
readonly NODE_NAME="${CLUSTER_NAME}-control-plane"

readonly SECRETS_FILE="k8s/base/secrets.env"
readonly MODE_FILE=".mode" # live or image, saved by setup.sh

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok() { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
die() {
  printf '\033[1;31merror:\033[0m %s\n' "$*" >&2
  exit 1
}

is_windows() {
  case "$(uname -s)" in
    MINGW* | MSYS* | CYGWIN*) return 0 ;;
    *) return 1 ;;
  esac
}

#######################################
# Print a folder path that docker.exe understands in "-v path:/app".
# Git Bash gives /e/my/folder, but Docker on Windows needs E:/my/folder.
# Arguments:
#   Folder path.
#######################################
host_path() {
  if is_windows; then
    (cd "$1" && pwd -W)
  else
    (cd "$1" && pwd)
  fi
}

require_tools() {
  local tool
  for tool in "$@"; do
    command -v "${tool}" >/dev/null 2>&1 \
      || die "'${tool}' not found. See Prerequisites in README.md."
  done
}

require_docker() {
  local err
  if ! err="$(docker info 2>&1 >/dev/null)"; then
    # On Linux, this happens when your user isn't in the docker group.
    if [[ "${err}" == *"permission denied"* ]]; then
      die "No permission to use Docker. Run: sudo usermod -aG docker \$USER, then log out and back in."
    fi
    die "Docker is not running. Start Docker and try again."
  fi
}

cluster_exists() {
  grep -qx "${CLUSTER_NAME}" < <(kind get clusters 2>/dev/null)
}

require_cluster() {
  cluster_exists \
    || die "Cluster '${CLUSTER_NAME}' not found. Run ./scripts/setup.sh first."
}

#######################################
# Run kubectl against our cluster and namespace,
# even if your current kubectl context points somewhere else.
# Arguments:
#   kubectl arguments.
#######################################
kc() {
  kubectl --context "${KUBE_CONTEXT}" --namespace "${NAMESPACE}" "$@"
}

#######################################
# Run "kubectl exec", with a terminal when there is one.
# The old Git Bash window (mintty) needs winpty for that.
# Arguments:
#   Arguments for "kubectl exec", e.g. deployment/app -- sh
#######################################
kc_exec() {
  local -a cmd=(kubectl --context "${KUBE_CONTEXT}" --namespace "${NAMESPACE}" exec -i)

  if [[ -t 0 && -t 1 ]]; then
    cmd+=(-t)
    if [[ "${TERM_PROGRAM:-}" == "mintty" ]] && command -v winpty >/dev/null 2>&1; then
      cmd=(winpty "${cmd[@]}")
    fi
  fi

  "${cmd[@]}" "$@"
}

#######################################
# Print the mode setup.sh saved: live (default) or image.
#######################################
read_mode() {
  if [[ -f "${MODE_FILE}" ]]; then
    cat "${MODE_FILE}"
  else
    echo live
  fi
}

#######################################
# Run a command in the PHP base image, with src/ mounted at /app.
# Used for Composer, so you don't need PHP installed on your machine.
# Arguments:
#   Command and its arguments, e.g. composer install
#######################################
docker_php() {
  if ! docker image inspect "${BASE_IMAGE}" >/dev/null 2>&1; then
    info "Building the PHP base image"
    docker build --file docker/Dockerfile --target base \
      --build-arg PHP_VERSION="${PHP_VERSION}" --tag "${BASE_IMAGE}" .
  fi

  local -a flags=(--rm --volume "$(host_path src):/app" --workdir /app)
  if ! is_windows; then
    # On Linux and macOS, create files as you, not as root.
    flags+=(--user "$(id -u):$(id -g)" --env COMPOSER_HOME=/tmp/composer)
  fi
  if [[ -t 0 && -t 1 ]]; then
    flags+=(--interactive --tty)
  fi

  docker run "${flags[@]}" "${BASE_IMAGE}" "$@"
}

#######################################
# Get src/ ready to be mounted into the pods (live mode).
#######################################
prepare_live_src() {
  # The pods don't use src/vendor, but your editor needs it for autocomplete.
  if [[ ! -d src/vendor ]]; then
    info "src/vendor is missing. Running composer install for your editor"
    docker_php composer install --no-interaction
  fi

  # php runs as user 82 in the pod. On Linux it can't write to folders you
  # own, so let everyone write to the two folders Laravel writes to.
  chmod -R a+rwX src/storage src/bootstrap/cache
}

#######################################
# Stop if the cluster was created without the src/ mount (live mode needs it).
#######################################
require_src_mount() {
  docker exec "${NODE_NAME}" test -f /app-src/artisan 2>/dev/null \
    || die "This cluster can't see src/. It was probably made before live mode existed. Run ./scripts/teardown.sh, then ./scripts/setup.sh."
}

#######################################
# Build the app and nginx images.
# Arguments:
#   Mode: live or image. Live mode adds Composer dev packages, because
#   the pods use the image's vendor/ folder (see k8s/overlays/live).
#######################################
build_images() {
  info "Building images (the first build takes a few minutes)"
  local composer_dev=false
  [[ "$1" == live ]] && composer_dev=true

  local target image
  for target in app nginx; do
    image="${APP_IMAGE}"
    [[ "${target}" == "nginx" ]] && image="${NGINX_IMAGE}"
    docker build --file docker/Dockerfile --target "${target}" \
      --build-arg PHP_VERSION="${PHP_VERSION}" \
      --build-arg COMPOSER_DEV="${composer_dev}" \
      --tag "${image}" .
  done
}

#######################################
# Copy the local images into the kind node.
# kind runs in its own container and can't see images on your machine.
#######################################
load_images() {
  info "Loading images into the cluster"
  kind load docker-image "${APP_IMAGE}" "${NGINX_IMAGE}" --name "${CLUSTER_NAME}"
}

#######################################
# Apply the manifests for a mode.
# Arguments:
#   Mode: live or image.
#######################################
apply_manifests() {
  [[ -f "${SECRETS_FILE}" ]] \
    || die "${SECRETS_FILE} is missing. Run ./scripts/setup.sh first."
  info "Applying k8s/overlays/$1"
  kc apply --kustomize "k8s/overlays/$1"
}

#######################################
# Restart the pods that use our images.
# The tag stays the same, so Kubernetes won't notice a new image by itself.
#######################################
restart_app() {
  info "Restarting app and worker"
  kc rollout restart deployment/app deployment/worker
}

wait_ready() {
  info "Waiting for pods (the first run pulls MySQL, give it a minute or two)"
  local resource
  for resource in statefulset/mysql deployment/app deployment/worker; do
    kc rollout status "${resource}" --timeout=5m
  done
}
