#!/usr/bin/env bash
#
# Rebuild the images, load them into the cluster and restart the pods.
# New migrations run by themselves when the app pod starts.
#
# Image mode: run this after every code change.
# Live mode: only needed after you change docker/ or k8s/.
#
# Usage: ./scripts/redeploy.sh

# shellcheck source=scripts/_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

main() {
  require_tools docker kind kubectl
  require_docker
  require_cluster

  local mode
  mode="$(read_mode)"
  if [[ "${mode}" == live ]]; then
    prepare_live_src
  fi

  build_images "${mode}"
  load_images
  apply_manifests "${mode}"
  restart_app
  wait_ready

  ok "Done (${mode} mode). Open ${APP_URL}"
}

main "$@"
