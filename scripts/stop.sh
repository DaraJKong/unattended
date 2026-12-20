#!/usr/bin/env bash
# Stop detached jobs of this run by name, and nothing else. Stopping by unit name cannot hit the user's
# programs or another agent's, which a kill by process name or pattern (pkill -f ...) can.
#
# Usage:  stop.sh <name> [<name>...]     stop these jobs (<UNIT_PREFIX>-<name>.service)
#         stop.sh --all                  stop every job and every capped command of this run
#   JOBS_DIR and UNIT_PREFIX as for detached.sh. A stopped job writes its done flag like any other
#   (result=success code=killed status=TERM), and a watcher on it reports it as stopped.
# Exit: 0 all named jobs are stopped (or were not running); 1 one of them could not be stopped; 2 usage error
set -uo pipefail
if [ $# -lt 1 ] || [ "$1" = "-h" ] || [ "$1" = "--help" ]; then
  awk 'NR > 1 && /^set -uo pipefail/ { exit } NR > 1' "$0" >&2; exit 2
fi
PREFIX="${UNIT_PREFIX:-ua}"
if ! [[ "$PREFIX" =~ ^[A-Za-z0-9_.-]+$ ]]; then
  echo "stop.sh: UNIT_PREFIX '$PREFIX' may only contain letters, digits, '.', '_' and '-'" >&2; exit 2
fi
units=()
if [ "$1" = "--all" ]; then
  while read -r u; do [ -n "$u" ] && units+=("$u"); done < <(
    { systemctl --user list-units --no-legend --plain "$PREFIX-*.service" 2>/dev/null
      systemctl --user list-units --no-legend --plain "$PREFIX-capped-*.scope" 2>/dev/null; } | awk '{print $1}')
  if [ ${#units[@]} -eq 0 ]; then echo "nothing of $PREFIX-* is running"; exit 0; fi
else
  for n in "$@"; do
    if ! [[ "$n" =~ ^[A-Za-z0-9_.-]+$ ]]; then echo "stop.sh: '$n' is not a job name" >&2; exit 2; fi
    units+=("$PREFIX-$n.service")
  done
fi
rc=0
for u in "${units[@]}"; do
  state="$(systemctl --user is-active "$u" 2>/dev/null || true)"
  case "$state" in
    active|activating|deactivating|reloading|refreshing)
      if systemctl --user stop "$u" 2>/dev/null; then echo "stopped $u"; else echo "could not stop $u" >&2; rc=1; fi ;;
    *) echo "$u is not running (${state:-unknown})" ;;
  esac
done
exit "$rc"
