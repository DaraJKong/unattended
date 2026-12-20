#!/usr/bin/env bash
# Run one command in a memory-capped systemd scope of its own, at low priority.
# For every command that runs a program whose memory use you cannot predict and that is not a detached job:
# a test run, a build, a script, a measurement, a helper's command.
# Why: when the kernel kills a process inside the Claude app's own scope for memory, systemd stops the whole app,
# with every session and helper in it. Inside this scope the command dies alone, and you read its exit status.
#
# Usage:  capped.sh <command> [args...]        e.g.  capped.sh python tools/check.py data/
#   Runs in the foreground with the caller's directory, environment and output, and returns the command's exit
#   status. 137 means the command was killed, as a rule by this cap.
# Optional environment:
#   MEM      memory cap (default: an eighth of the machine's RAM, at least 1G and at most 8G). It is a ceiling
#            against runaway growth, not a working size: raise it only after budget.sh shows the room.
#   SWAPMAX  swap cap (default 256M)
#   CPUQ     CPU quota; 400% = four cores (default: a quarter of the cores, at least 100%)
#   OOMADJ   the command's OOM score adjustment (default 500): under memory pressure it goes before the user's
#            programs
#   VENV     virtualenv whose bin/ goes first on PATH (default: ./.venv when it exists)
#   UNIT_PREFIX  when set, the scope is named <prefix>-capped-<pid>-<n>.scope, so that it carries the run's name
#            like its detached jobs do (the run folder's run.sh sets it; jobs.sh lists such scopes while they run)
# Long or heavy work (over about two minutes, or over about 1 GB) belongs in detached.sh instead.
# Exit: the command's status; 2 usage error; 126 no systemd user scope available (the command is NOT run).
set -uo pipefail
if [ $# -lt 1 ] || [ "$1" = "-h" ] || [ "$1" = "--help" ]; then
  awk 'NR > 1 && /^set -uo pipefail/ { exit } NR > 1' "$0" >&2; exit 2
fi
[ "$1" = "--" ] && shift
[ $# -ge 1 ] || { echo "capped.sh: no command given" >&2; exit 2; }
if ! command -v systemd-run >/dev/null 2>&1 || ! systemctl --user show-environment >/dev/null 2>&1; then
  echo "capped.sh: systemd user scopes are not available here; not running the command without a cap." >&2
  echo "  See the skill's notes on machines without systemd before running it another way." >&2
  exit 126
fi
MEM="${MEM:-}"
if [ -z "$MEM" ]; then
  MEM="$(awk '/^MemTotal:/ { m = int($2 / 1024 / 8); if (m < 1024) m = 1024; if (m > 8192) m = 8192; print m "M" }' /proc/meminfo 2>/dev/null)"
  MEM="${MEM:-2048M}"
fi
if ! [[ "$MEM" =~ ^[0-9]+(\.[0-9]+)?[KMGT]?$ ]]; then
  echo "capped.sh: MEM '$MEM' is not a size like 2500M or 4G" >&2; exit 2
fi
OOMADJ="${OOMADJ:-500}"
if ! [[ "$OOMADJ" =~ ^-?[0-9]+$ ]] || [ "$OOMADJ" -lt -1000 ] || [ "$OOMADJ" -gt 1000 ]; then
  echo "capped.sh: OOMADJ '$OOMADJ' is not a number from -1000 to 1000" >&2; exit 2
fi
CPUQ="${CPUQ:-}"
if [ -z "$CPUQ" ]; then q=$(( $(nproc) * 25 )); [ "$q" -lt 100 ] && q=100; CPUQ="$q%"; fi
if ! [[ "$CPUQ" =~ ^[0-9]+%$ ]]; then echo "capped.sh: CPUQ '$CPUQ' is not a quota like 400%" >&2; exit 2; fi
VENV_DIR="${VENV:-}"
[ -z "$VENV_DIR" ] && [ -d .venv/bin ] && VENV_DIR="$(pwd)/.venv"
[ -n "$VENV_DIR" ] && PATH="$VENV_DIR/bin:$PATH"
export PATH
if [ -n "${UNIT_PREFIX:-}" ] && ! [[ "$UNIT_PREFIX" =~ ^[A-Za-z0-9_.-]+$ ]]; then
  echo "capped.sh: UNIT_PREFIX '$UNIT_PREFIX' may only contain letters, digits, '.', '_' and '-'" >&2; exit 2
fi
UNIT="${UNIT_PREFIX:+$UNIT_PREFIX-}capped-$$-$RANDOM.scope"
# The inner shell raises its own OOM score (allowed without privileges), then becomes the command.
# (The braces keep the shell's own "Killed" notice, with this whole command line in it, off the screen.)
exec 3>&2
{ systemd-run --user --scope --quiet --unit="$UNIT" \
    -p MemoryMax="$MEM" -p MemorySwapMax="${SWAPMAX:-256M}" -p CPUQuota="$CPUQ" \
    -- nice -n 19 /bin/sh -c 'echo "$0" > /proc/self/oom_score_adj 2>/dev/null; exec "$@"' "$OOMADJ" "$@" 2>&3 3>&-
  rc=$?
} 2>/dev/null
exec 3>&-
# A scope that was killed for memory stays behind as "failed" until it is reset.
res="$(systemctl --user show "$UNIT" -p Result --value 2>/dev/null || true)"
systemctl --user reset-failed "$UNIT" 2>/dev/null || true
if [ "$res" = "oom-kill" ]; then
  echo "capped.sh: the command reached the memory cap ($MEM) and was killed. Find out why it grew before raising MEM; run budget.sh first." >&2
elif [ "$rc" = 137 ]; then
  echo "capped.sh: the command was killed (status 137), most likely at the memory cap ($MEM). Find out why it grew before raising MEM; run budget.sh first." >&2
fi
exit "$rc"
