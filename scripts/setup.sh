#!/usr/bin/env bash
#
# First-time setup. Safe to run again.
#   1. Creates a new Laravel app in src/ if src/ is empty
#   2. Creates k8s/base/secrets.env with random passwords
#   3. Creates the kind cluster, with src/ shared into it
#   4. Builds the images, loads them into the cluster and deploys
#
# Usage:
#   ./scripts/setup.sh           # live mode: edits in src/ show up right away
#   ./scripts/setup.sh --image   # image mode: code is copied into the images
#   ./scripts/setup.sh --live    # back to live mode
#
# The mode is saved in .mode, so later runs and redeploy.sh use it too.

# shellcheck source=scripts/_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

#######################################
# Create a fresh Laravel app in src/, using Composer inside Docker.
# It uses the same PHP image the app runs on, so Composer picks
# package versions that work with it.
#######################################
create_laravel_app() {
  info "src/ is empty. Creating a new Laravel app"

  # create-project needs an empty folder, but src/ has .gitkeep.
  # So we create the app in /tmp first, then copy it into src/.
  docker_php sh -c "composer create-project --prefer-dist --no-interaction laravel/laravel /tmp/app ${LARAVEL_VERSION} \
    && cp -a /tmp/app/. /app/"

  ok "Laravel app created in src/"
}

random_password() {
  head -c 24 /dev/urandom | base64 | tr -d '/+='
}

create_secrets() {
  info "Creating ${SECRETS_FILE} with random values"
  cat >"${SECRETS_FILE}" <<EOF
APP_KEY=base64:$(head -c 32 /dev/urandom | base64)
DB_PASSWORD=$(random_password)
DB_ROOT_PASSWORD=$(random_password)
EOF
}

#######################################
# Create the kind cluster. kind needs the full path to src/, so we fill it
# into a copy of kind/cluster.yaml first.
#######################################
create_cluster() {
  info "Creating kind cluster '${CLUSTER_NAME}'"
  sed "s|SRC_DIR|$(host_path src)|" kind/cluster.yaml >kind/cluster.local.yaml
  kind create cluster --name "${CLUSTER_NAME}" --config kind/cluster.local.yaml
}

main() {
  local mode
  mode="$(read_mode)"
  case "${1:-}" in
    "") ;;
    --live) mode=live ;;
    --image) mode=image ;;
    *) die "Unknown option '$1'. Use --live or --image." ;;
  esac

  require_tools docker kind kubectl
  require_docker

  if [[ ! -f src/artisan ]]; then
    if [[ -n "$(find src -mindepth 1 -maxdepth 1 ! -name .gitkeep | head -n 1)" ]]; then
      die "src/ has files but no 'artisan' file. Put a Laravel project in src/ or empty it."
    fi
    create_laravel_app
  fi

  [[ -f "${SECRETS_FILE}" ]] || create_secrets

  if cluster_exists; then
    info "Cluster '${CLUSTER_NAME}' already exists"
  else
    create_cluster
  fi

  # From now on, plain "kubectl" commands go to this cluster and namespace.
  kubectl config use-context "${KUBE_CONTEXT}" >/dev/null
  kubectl config set-context --current --namespace "${NAMESPACE}" >/dev/null

  if [[ "${mode}" == live ]]; then
    require_src_mount
    prepare_live_src
  fi
  echo "${mode}" >"${MODE_FILE}"

  local already_deployed=false
  if kc get deployment app >/dev/null 2>&1; then
    already_deployed=true
  fi

  build_images "${mode}"
  load_images
  apply_manifests "${mode}"
  if [[ "${already_deployed}" == true ]]; then
    restart_app
  fi
  wait_ready

  ok "Done (${mode} mode). Open ${APP_URL}"
  if [[ "${mode}" == live ]]; then
    ok "Edit files in src/ and refresh the browser. No rebuild needed."
  fi
}

main "$@"
