#!/usr/bin/env bash
#
# Run this after you change code in src/.
# Rebuilds the images, loads them into the cluster and restarts the pods.
# New migrations run by themselves when the app pod starts.
#
# Usage: ./scripts/redeploy.sh

# shellcheck source=scripts/_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

main() {
  require_tools docker kind kubectl
  require_docker
  require_cluster

  build_images
  load_images
  apply_manifests
  restart_app
  wait_ready

  ok "Done. Open ${APP_URL}"
}

main "$@"
