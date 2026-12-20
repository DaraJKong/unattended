#!/usr/bin/env bash
# List the unattended runs registered on this machine: run folder, STATUS, and which of them belong to a
# session. Use it when a resume does not know its run folder, and before starting a run, to see who else
# shares the machine and the plan's usage limits.
#
# Usage:  runs.sh [<session id>]        (without an id: CLAUDE_CODE_SESSION_ID, when the environment has one)
#   A run registered for that session is marked "<- this session".
#   ALL=1 also lists runs whose state file says DONE or STOPPED.
# Exit: 0 (also when there are none)
sid="${1:-${CLAUDE_CODE_SESSION_ID:-}}"
reg="${XDG_STATE_HOME:-$HOME/.local/state}/claude-unattended/runs"
found=0
if [ -d "$reg" ]; then
  for f in "$reg"/*; do
    [ -f "$f" ] || continue
    d="$(sed -n 's/^dir=//p' "$f" | head -n 1)"
    [ -n "$d" ] || continue
    if [ ! -f "$d/STATE.md" ]; then
      [ "${ALL:-0}" = 1 ] && echo "$d   (no state file there any more)"
      continue
    fi
    st="$(grep -m 1 '^STATUS:' "$d/STATE.md" 2>/dev/null | cut -c1-110)"
    case "$st" in "STATUS: DONE"*|"STATUS: STOPPED"*) [ "${ALL:-0}" = 1 ] || continue ;; esac
    mine=""
    if [ -n "$sid" ] && grep -q -x -F "session=$sid" "$f" 2>/dev/null; then mine="   <- this session"; fi
    echo "$d$mine"
    echo "    ${st:-STATUS: (no STATUS line)}"
    echo "    units $(basename "$f")-*, started $(sed -n 's/^started=//p' "$f" | head -n 1)"
    found=$((found + 1))
  done
fi
if [ "$found" = 0 ]; then echo "no open unattended run is registered on this machine${ALL:+ (ALL=1 given)}"; fi
exit 0
