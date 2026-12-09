#!/usr/bin/env bash
#
# First-time setup. Safe to run again.
#   1. Creates a new Laravel app in src/ if src/ is empty
#   2. Creates k8s/secrets.env with random passwords
#   3. Creates the kind cluster
#   4. Builds the images, loads them into the cluster and deploys
#
# Usage: ./scripts/setup.sh

# shellcheck source=scripts/_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

#######################################
# Create a fresh Laravel app in src/, using Composer inside Docker.
# It uses the same PHP image the app runs on, so Composer picks
# package versions that work with it.
#######################################
create_laravel_app() {
  info "src/ is empty. Creating a new Laravel app"

  docker build --file docker/Dockerfile --target base \
    --build-arg PHP_VERSION="${PHP_VERSION}" --tag "${BASE_IMAGE}" .

  local -a user_flags=()
  if ! is_windows; then
    # On Linux and macOS, create the files as you, not as root.
    user_flags=(--user "$(id -u):$(id -g)" --env COMPOSER_HOME=/tmp/composer)
  fi

  # create-project needs an empty folder, but src/ has .gitkeep.
  # So we create the app in /tmp first, then copy it into src/.
  docker run --rm ${user_flags[@]+"${user_flags[@]}"} \
    --volume "$(host_path src):/app" "${BASE_IMAGE}" \
    sh -c "composer create-project --prefer-dist --no-interaction laravel/laravel /tmp/app ${LARAVEL_VERSION} \
      && cp -a /tmp/app/. /app/"

  ok "Laravel app created in src/"
}

random_password() {
  head -c 24 /dev/urandom | base64 | tr -d '/+='
}

create_secrets() {
  info "Creating k8s/secrets.env with random values"
  cat >k8s/secrets.env <<EOF
APP_KEY=base64:$(head -c 32 /dev/urandom | base64)
DB_PASSWORD=$(random_password)
DB_ROOT_PASSWORD=$(random_password)
EOF
}

create_cluster() {
  info "Creating kind cluster '${CLUSTER_NAME}'"
  kind create cluster --name "${CLUSTER_NAME}" --config kind/cluster.yaml
}

main() {
  require_tools docker kind kubectl
  require_docker

  if [[ ! -f src/artisan ]]; then
    if [[ -n "$(find src -mindepth 1 -maxdepth 1 ! -name .gitkeep | head -n 1)" ]]; then
      die "src/ has files but no 'artisan' file. Put a Laravel project in src/ or empty it."
    fi
    create_laravel_app
  fi

  [[ -f k8s/secrets.env ]] || create_secrets

  if cluster_exists; then
    info "Cluster '${CLUSTER_NAME}' already exists"
  else
    create_cluster
  fi

  # From now on, plain "kubectl" commands go to this cluster and namespace.
  kubectl config use-context "${KUBE_CONTEXT}" >/dev/null
  kubectl config set-context --current --namespace "${NAMESPACE}" >/dev/null

  local already_deployed=false
  if kc get deployment app >/dev/null 2>&1; then
    already_deployed=true
  fi

  build_images
  load_images
  apply_manifests
  if [[ "${already_deployed}" == true ]]; then
    restart_app
  fi
  wait_ready

  ok "Done. Open ${APP_URL}"
}

main "$@"
