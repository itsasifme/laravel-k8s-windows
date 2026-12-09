#!/usr/bin/env bash
#
# Run an artisan command inside the app pod.
#
# Usage:
#   ./scripts/artisan.sh migrate:status
#   ./scripts/artisan.sh tinker

# shellcheck source=scripts/_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

main() {
  require_tools kubectl
  (($# > 0)) || die "Usage: ./scripts/artisan.sh <command> [options]"

  kc_exec deployment/app --container php -- php artisan "$@"
}

main "$@"
