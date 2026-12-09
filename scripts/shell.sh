#!/usr/bin/env bash
#
# Open a shell inside a container.
#
# Usage:
#   ./scripts/shell.sh           # php (the app pod)
#   ./scripts/shell.sh nginx     # also: worker, mysql

# shellcheck source=scripts/_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

main() {
  require_tools kubectl

  local -a target
  case "${1:-php}" in
    php) target=(deployment/app --container php) ;;
    nginx) target=(deployment/app --container nginx) ;;
    worker) target=(deployment/worker) ;;
    mysql) target=(statefulset/mysql) ;;
    *) die "Unknown container '$1'. Use one of: php, nginx, worker, mysql." ;;
  esac

  kc_exec "${target[@]}" -- sh
}

main "$@"
