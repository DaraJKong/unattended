#!/usr/bin/env bash
# Wait until detached jobs end, then print how each ended and the end of its log.
# Run it right after detached.sh as a Bash call of its own with run_in_background: you are woken when it exits,
# whatever happened. Do not start it with "&" inside another command: that call returns at once, and nothing
# wakes you when the job ends.
#
# Usage:  watch_job.sh <name> [<name>...] [max-hours]      (JOBS_DIR and UNIT_PREFIX as for detached.sh)
#   With several names it exits 0 when every job has succeeded, and at once when one of them fails or vanishes;
#   it then names the jobs that are still running, so that you can arm a watcher for them again.
#   max-hours is a number as the last argument, or MAXH in the environment (default 8). A number in the last place
#   that is the name of a job (it has a log, a done flag or a running unit) is watched as a job; with MAXH set,
#   every argument is a job name. Job names that start with a letter avoid the question.
# Exit:   0  every job exited with status 0
#         1  a job ended any other way (exit code, out of memory, timeout, stopped by the disk guard, stopped or
#            killed by a signal: see the printed result line)
#         3  a unit is gone and no done flag appeared (stopped from outside, a reboot, or the flag could not be
#            written, as on a full disk)
#         4  still running after max-hours: check it, then re-arm the watcher
#         5  a log has not grown for STALL_MIN minutes (only when STALL_MIN is set; a job that still waits for its
#            AFTER jobs does not count): maybe hung, check it
#         2  usage error
# POLL=<seconds> sets the check interval (default 15). TAIL=<lines> sets how much of each log is printed
# (default 15; 6 with several jobs).
set -uo pipefail
if [ $# -lt 1 ]; then awk 'NR > 1 && /^set -uo pipefail/ { exit } NR > 1' "$0" >&2; exit 2; fi
names=("$@")
PREFIX="${UNIT_PREFIX:-ua}"
JOBS="${JOBS_DIR:-.unattended/jobs}"
if [ -z "${MAXH:-}" ]; then
  MAXH=8
  last="${names[$(( ${#names[@]} - 1 ))]}"
  if [ ${#names[@]} -ge 2 ] && [[ "$last" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
    # A number in the last place is max-hours, unless a job of that name exists: then it is watched.
    if [ -e "$JOBS/$last.log" ] || [ -e "$JOBS/$last.done" ] ||
       systemctl --user is-active --quiet "$PREFIX-$last.service" 2>/dev/null; then
      echo "note: '$last' is the name of a job, so it is watched as a job; for a time limit, set MAXH=<hours>"
    else
      MAXH="$last"; unset "names[$(( ${#names[@]} - 1 ))]"
    fi
  fi
fi
if ! [[ "$MAXH" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then echo "watch_job.sh: max-hours '$MAXH' is not a number" >&2; exit 2; fi
LIMIT="$(awk -v h="$MAXH" 'BEGIN { printf "%d", h * 3600 }')"
POLL="${POLL:-15}"
STALL_MIN="${STALL_MIN:-0}"
N=${#names[@]}
if [ "$N" -gt 1 ]; then TAIL="${TAIL:-6}"; else TAIL="${TAIL:-15}"; fi
start=$(date +%s)
declare -a ok gone
for i in "${!names[@]}"; do ok[$i]=0; gone[$i]=0; done

report() {   # <name> <text>
  echo "job $1 ($PREFIX-$1.service): $2"
  if [ -f "$JOBS/$1.log" ]; then echo "--- last lines of $JOBS/$1.log"; tail -n "$TAIL" "$JOBS/$1.log"; fi
}
others() {   # after a failure of job <index>: say what the other jobs are doing
  local i n rest=()
  for i in "${!names[@]}"; do
    [ "$i" = "$1" ] && continue
    [ "${ok[$i]}" = 1 ] && continue
    n="${names[$i]}"
    if [ -f "$JOBS/$n.done" ]; then echo "job $n: has ended too: $(cat "$JOBS/$n.done")"; else rest+=("$n"); fi
  done
  if [ ${#rest[@]} -gt 0 ]; then
    echo "not finished and no longer watched: ${rest[*]}  (arm a watcher for them again, or stop them)"
  fi
}
waiting_for_after() {   # the job's command has not started: it still waits for its AFTER jobs
  local l; l="$(tail -n 1 "$JOBS/$1.log" 2>/dev/null)"
  [[ "$l" == "[after] "* && "$l" != "[after] starting"* ]]
}
why() {   # <done line>: a plain word for how the job ended
  case "$1" in
    *"note=disk-low"*)     echo "STOPPED BY THE DISK GUARD (free space fell under DISK_MIN: make room before a relaunch)" ;;
    *"note=log-too-big"*)  echo "STOPPED BY THE GUARD (its log passed LOG_MAX: find out what it prints without end, and delete the log once read)" ;;
    *"note=after-failed"*) echo "NOT RUN (a job it waited for with AFTER did not succeed)" ;;
    "result=oom-kill"*)    echo "OUT OF MEMORY (it reached its cap: run budget.sh, then raise the cap or lower the load)" ;;
    "result=timeout"*)     echo "TIMED OUT (it ran past MAXTIME)" ;;
    *"code=killed"*|*"code=dumped"*) echo "STOPPED or KILLED" ;;
    *)                     echo "FAILED" ;;
  esac
}

while :; do
  left=0; anygone=0
  for i in "${!names[@]}"; do
    [ "${ok[$i]}" = 1 ] && continue
    n="${names[$i]}"; DONE="$JOBS/$n.done"
    if [ -f "$DONE" ]; then
      line="$(cat "$DONE")"
      # simple runners write only the exit code
      if [[ "$line" =~ ^[[:space:]]*0[[:space:]]*$ ]]; then report "$n" "finished: exit code 0"; ok[$i]=1; continue; fi
      if [[ "$line" =~ ^[[:space:]]*[0-9]+[[:space:]]*$ ]]; then report "$n" "FAILED: exit code $line"; others "$i"; exit 1; fi
      if [[ "$line" == "result=success code=exited status=0 "* ]]; then report "$n" "finished: $line"; ok[$i]=1; continue; fi
      # systemd calls a stop by signal (systemctl stop, shutdown) result=success: it is reported as not finished
      report "$n" "$(why "$line"): $line"; others "$i"; exit 1
    fi
    left=$((left + 1))
    state="$(systemctl --user is-active "$PREFIX-$n.service" 2>/dev/null || true)"
    case "$state" in
      active|activating|deactivating|reloading|refreshing) gone[$i]=0 ;;
      *) gone[$i]=$(( ${gone[$i]} + 1 )); anygone=1
         # give ExecStopPost a moment to write the flag before calling the unit lost
         if [ "${gone[$i]}" -ge 3 ]; then
           report "$n" "unit is '${state:-unknown}' and no done flag appeared (stopped from outside, a reboot, or a full disk: run jobs.sh and budget.sh)"
           others "$i"; exit 3
         fi ;;
    esac
    now=$(date +%s)
    if [ $((now - start)) -ge "$LIMIT" ]; then report "$n" "still $state after ${MAXH} h"; others "$i"; exit 4; fi
    if [ "$STALL_MIN" -gt 0 ] && [ -f "$JOBS/$n.log" ] && ! waiting_for_after "$n"; then
      age=$(( now - $(stat -c %Y "$JOBS/$n.log") ))
      if [ "$age" -ge $((STALL_MIN * 60)) ]; then
        report "$n" "log unchanged for $((age / 60)) min (unit $state)"; others "$i"; exit 5
      fi
    fi
  done
  if [ "$left" = 0 ]; then
    [ "$N" -gt 1 ] && echo "all $N jobs finished: ${names[*]}"
    exit 0
  fi
  if [ "$anygone" = 1 ]; then sleep 2; else sleep "$POLL"; fi
done
