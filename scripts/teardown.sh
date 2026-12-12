#!/usr/bin/env bash
#
# Delete the kind cluster, including the MySQL data.
# Your code in src/ and k8s/base/secrets.env stay.
#
# Usage:
#   ./scripts/teardown.sh        # asks first
#   ./scripts/teardown.sh -y     # no question

# shellcheck source=scripts/_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

main() {
  require_tools kind

  if ! cluster_exists; then
    info "Cluster '${CLUSTER_NAME}' doesn't exist. Nothing to do."
    return 0
  fi

  if [[ "${1:-}" != "-y" ]]; then
    local answer
    read -r -p "Delete cluster '${CLUSTER_NAME}' and its database? [y/N] " answer
    if [[ "${answer}" != [yY] ]]; then
      echo "Cancelled."
      return 0
    fi
  fi

  kind delete cluster --name "${CLUSTER_NAME}"
  ok "Cluster deleted"
}

main "$@"
