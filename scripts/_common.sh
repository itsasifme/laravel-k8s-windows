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

build_images() {
  info "Building images (the first build takes a few minutes)"
  local target image
  for target in app nginx; do
    image="${APP_IMAGE}"
    [[ "${target}" == "nginx" ]] && image="${NGINX_IMAGE}"
    docker build --file docker/Dockerfile --target "${target}" \
      --build-arg PHP_VERSION="${PHP_VERSION}" --tag "${image}" .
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

apply_manifests() {
  [[ -f k8s/secrets.env ]] \
    || die "k8s/secrets.env is missing. Run ./scripts/setup.sh first."
  info "Applying k8s/"
  kc apply --kustomize k8s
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
