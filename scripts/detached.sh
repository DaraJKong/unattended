#!/usr/bin/env bash
# Run a long or heavy job as a transient systemd --user service: memory-capped, low priority, logged, and not a
# child process of the Claude app. An out-of-memory kill or a crash of the job then cannot take the session down,
# and the job keeps running while the session is stopped at a usage limit or the app is closed.
#
# Usage:  detached.sh <name> <mem-cap> -- <command> [args...]
#   <name>     short job name, letters/digits/._- only; the unit is <UNIT_PREFIX>-<name>.service
#   <mem-cap>  systemd MemoryMax, e.g. 1500M or 6G. Size it from free memory measured just before launch.
#   <command>  run as given (no shell). For pipelines or several steps: bash -c '...' or a script file. Keep such
#              a file in the run folder, not in /tmp or a scratchpad: a relaunch after a pause must still find it.
#
# Optional environment, read by this script. It is NOT passed on to the job: systemd starts the unit with an
# environment of its own (PATH, HOME, PYTHONUNBUFFERED=1), so use JOB_ENV for the job's own variables.
#   JOBS_DIR     folder for logs and done flags (default: ./.unattended/jobs under the current directory)
#   UNIT_PREFIX  unit name prefix (default: ua). One prefix per run, so that jobs.sh shows only this run's jobs.
#   DIR          the job's working directory (default: the current directory)
#   CPUQ         CPU quota; 400% = four cores (default: a quarter of the cores, at least 100%)
#   SWAPMAX      MemorySwapMax (default 512M; keeps a capped job from thrashing swap)
#   OOMADJ       OOMScoreAdjust (default 500): when the whole machine runs short of memory, this job is killed
#                before the user's programs
#   VENV         virtualenv whose bin/ goes first on PATH (default: ./.venv in the working directory, if any)
#   JOB_ENV      variables for the job, separated by spaces: NAME (with the value it has here) or NAME=value.
#                For a value with spaces, export the variable and give its name.
#   AFTER        names of other jobs of this run, separated by commas. The unit starts now, but its command
#                waits until each of them has written a done flag that says success. If one of them fails, or
#                vanishes without a flag, this job ends with exit status 90 and its command never runs.
#                The jobs named must be running or finished: start them first.
#   RETRY        run the command again when it fails, up to this many more times (default 0), RETRY_WAIT seconds
#                apart (default 60). For commands that are safe to run again (they resume, or redo the same
#                thing): a job then gets past a passing fault while the session is paused and cannot relaunch it.
#                A command that was killed (out of memory, stopped) is not run again.
#   DISK_MIN     megabytes that must stay free where the job works and where its log goes (default 2048; 0
#                switches this off). With less, the job is not started (exit 5); a running job is stopped with
#                status 75 and "note=disk-low" in its done flag, before the disk is full.
#   LOG_MAX      megabytes the job's log may reach (default 2048; 0 = no limit). Past it the job is stopped with
#                status 75 and "note=log-too-big": a job that prints without end fills the disk.
#   INHIBIT=1    hold an idle/sleep inhibitor while the command runs (systemd-inhibit), so the machine does not
#                idle-sleep in the middle of a long job while nobody uses it
#   MAXTIME      stop the job after this long (systemd RuntimeMaxSec, e.g. 6h), so a hung job ends; off by
#                default. The time spent waiting for AFTER jobs counts.
#
# Files:
#   $JOBS_DIR/<name>.log    stdout and stderr (an older log is kept as <name>.log.prev)
#   $JOBS_DIR/<name>.cmd    how the job was launched (time, caps, options, the command), for a later relaunch
#   $JOBS_DIR/<name>.done   one line, written when the unit stops for any reason, crash and OOM kill included:
#                           result=<success|exit-code|signal|oom-kill|timeout|...> code=<exited|killed|dumped>
#                           status=<exit status or signal> ended=<ISO time> [note=<why the guard stopped it>]
# Exit:   0 started; 2 usage error; 3 a job of this name is already running; 4 an AFTER job is unknown or
#         failed; 5 too little free disk space; 6 systemd user services are not available here
# Stop:   systemctl --user stop <UNIT_PREFIX>-<name>.service   (or the run folder's stop.sh <name>)
# Watch:  watch_job.sh <name>   (a Bash call of its own with run_in_background; never with "&")
set -euo pipefail

usage() { awk 'NR > 1 && /^set -euo pipefail/ { exit } NR > 1' "$0" >&2; }
if [ $# -lt 3 ]; then usage; exit 2; fi
NAME="$1"; MEM="$2"; shift 2
[ "${1:-}" = "--" ] && shift
[ $# -ge 1 ] || { echo "detached.sh: no command given" >&2; exit 2; }
okname() { [[ "$1" =~ ^[A-Za-z0-9_.-]+$ ]]; }
oknum() { [[ "$1" =~ ^[0-9]+$ ]]; }
if ! okname "$NAME"; then
  echo "detached.sh: job name '$NAME' may only contain letters, digits, '.', '_' and '-'" >&2; exit 2
fi
if ! [[ "$MEM" =~ ^[0-9]+(\.[0-9]+)?[KMGT]?$ ]]; then
  echo "detached.sh: memory cap '$MEM' is not a size like 1500M or 6G" >&2; exit 2
fi
OOMADJ="${OOMADJ:-500}"
if ! [[ "$OOMADJ" =~ ^-?[0-9]+$ ]] || [ "$OOMADJ" -lt -1000 ] || [ "$OOMADJ" -gt 1000 ]; then
  echo "detached.sh: OOMADJ '$OOMADJ' is not a number from -1000 to 1000" >&2; exit 2
fi
RETRY="${RETRY:-0}"; RETRY_WAIT="${RETRY_WAIT:-60}"; DISK_MIN="${DISK_MIN:-2048}"; LOG_MAX="${LOG_MAX:-2048}"
for v in RETRY RETRY_WAIT DISK_MIN LOG_MAX; do
  if ! oknum "${!v}"; then echo "detached.sh: $v '${!v}' is not a whole number" >&2; exit 2; fi
done
if ! command -v systemd-run >/dev/null 2>&1 || ! systemctl --user show-environment >/dev/null 2>&1; then
  echo "detached.sh: systemd user services are not available here (no systemd-run, or no user manager to talk to)." >&2
  echo "  Not starting '$NAME' without a cap and outside the app's reach; see the skill's notes on machines without systemd." >&2
  exit 6
fi

PREFIX="${UNIT_PREFIX:-ua}"
if ! okname "$PREFIX"; then
  echo "detached.sh: UNIT_PREFIX '$PREFIX' may only contain letters, digits, '.', '_' and '-'" >&2; exit 2
fi
UNIT="$PREFIX-$NAME.service"
JOBS="$(mkdir -p "${JOBS_DIR:-.unattended/jobs}" && cd "${JOBS_DIR:-.unattended/jobs}" && pwd)"
WORK="$(cd "${DIR:-.}" 2>/dev/null && pwd)" || { echo "detached.sh: DIR '${DIR:-.}' is not a folder" >&2; exit 2; }
# These paths go into systemd properties and small generated scripts: refuse the few characters that could not
# be passed on safely, instead of quoting them wrongly.
for p in "$JOBS" "$WORK"; do
  case "$p" in *[\"\'\\\$\`]*|*$'\n'*)
    echo "detached.sh: the path '$p' contains a quote, backslash, dollar sign, backquote or line break;" >&2
    echo "  these scripts cannot hand such a path to systemd safely. Use a folder without them." >&2; exit 2 ;;
  esac
done
LOG="$JOBS/$NAME.log"; DONE="$JOBS/$NAME.done"; CMDF="$JOBS/$NAME.cmd"
POST="$JOBS/.$NAME.poststop.sh"; GUARD="$JOBS/.$NAME.guard.sh"; NOTE="$JOBS/.$NAME.note"

running() { case "$(systemctl --user is-active "$1" 2>/dev/null || true)" in
  active|activating|deactivating|reloading|refreshing) return 0 ;; *) return 1 ;; esac; }
succeeded() {   # a done flag that says success (the second form is what simple runners write: a bare exit code)
  local line; line="$(cat "$1" 2>/dev/null || true)"
  [[ "$line" == "result=success code=exited status=0 "* || "$line" =~ ^[[:space:]]*0[[:space:]]*$ ]]
}
free_mb() { df -Pm "$1" 2>/dev/null | awk 'NR == 2 { print $4 }'; }

# Variables for the job.
ENVARGS=(); ENVNAMES=()
read -r -a envwords <<< "${JOB_ENV:-}"
for w in ${envwords[@]+"${envwords[@]}"}; do
  n="${w%%=*}"
  if ! [[ "$n" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
    echo "detached.sh: JOB_ENV: '$n' is not a variable name" >&2; exit 2
  fi
  if [[ "$w" == *=* ]]; then v="${w#*=}"
  elif [ -n "${!n+x}" ]; then v="${!n}"
  else echo "detached.sh: JOB_ENV names $n, which is not set here (write $n=value, or export it first)" >&2; exit 2
  fi
  ENVARGS+=(--setenv="$n=$v"); ENVNAMES+=("$n")
done

# Refuse to start a second copy: after a resume the same job may already be running.
if running "$UNIT"; then
  echo "detached.sh: $UNIT is already running; watch it, or stop it first (systemctl --user stop $UNIT)" >&2
  exit 3
fi

# Jobs to wait for: each must be running now, or have finished with success.
AFTERS=()
if [ -n "${AFTER:-}" ]; then
  IFS=', ' read -r -a afterwords <<< "$AFTER"
  for a in ${afterwords[@]+"${afterwords[@]}"}; do
    [ -n "$a" ] || continue
    if ! okname "$a" || [ "$a" = "$NAME" ]; then
      echo "detached.sh: AFTER: '$a' is not the name of another job" >&2; exit 2
    fi
    # (the flag is tested again after the unit: a job may finish between the two looks)
    if [ ! -f "$JOBS/$a.done" ] && ! running "$PREFIX-$a.service" && [ ! -f "$JOBS/$a.done" ]; then
      echo "detached.sh: AFTER=$a: $PREFIX-$a.service is not running and has no done flag in $JOBS; start it first" >&2
      exit 4
    fi
    if [ -f "$JOBS/$a.done" ] && ! succeeded "$JOBS/$a.done"; then
      echo "detached.sh: AFTER=$a: that job did not succeed ($(cat "$JOBS/$a.done")); not starting $NAME" >&2
      exit 4
    fi
    AFTERS+=("$a")
  done
fi

# Room on the disk, where the job works and where its log goes.
DISK2=""
[ "$(stat -c %d "$WORK" 2>/dev/null)" != "$(stat -c %d "$JOBS" 2>/dev/null)" ] && DISK2="$JOBS"
if [ "$DISK_MIN" -gt 0 ]; then
  for p in "$WORK" "$DISK2"; do
    [ -n "$p" ] || continue
    f="$(free_mb "$p")"
    if [ -n "$f" ] && [ "$f" -lt "$DISK_MIN" ]; then
      echo "detached.sh: only $f MB free on the filesystem of $p (DISK_MIN is $DISK_MIN MB); not starting $NAME." >&2
      echo "  Make room among the files this run created, or lower DISK_MIN if the job is known to need little." >&2
      exit 5
    fi
  done
fi

systemctl --user reset-failed "$UNIT" 2>/dev/null || true
rm -f "$DONE" "$DONE.tmp" "$NOTE"
[ -s "$LOG" ] && mv -f "$LOG" "$LOG.prev"
: > "$LOG"

# The done flag is written by ExecStopPost, which systemd runs however the main process ended.
cat > "$POST" <<POSTEOF
#!/bin/sh
note=""
if [ -s '$NOTE' ]; then note=" note=\$(head -c 40 '$NOTE' | tr -cd 'A-Za-z0-9._-')"; fi
printf 'result=%s code=%s status=%s ended=%s%s\n' "\$SERVICE_RESULT" "\$EXIT_CODE" "\$EXIT_STATUS" "\$(date -Is)" "\$note" > '$DONE.tmp'
mv -f '$DONE.tmp' '$DONE'
rm -f '$NOTE'
POSTEOF
chmod +x "$POST"

# The guard is the unit's main process: it waits for the AFTER jobs, runs the command, runs it again if RETRY
# allows, and stops it when the disk runs low or the log grows past its limit.
cat > "$GUARD" <<'GUARDEOF'
#!/bin/bash
# Written by detached.sh; positional arguments, then "--" and the command.
jobs="$1"; prefix="$2"; name="$3"; after="$4"; diskmin="$5"; path1="$6"; path2="$7"; logmax="$8"; tries="$9"
rwait="${10}"; shift 10; [ "${1:-}" = "--" ] && shift
log="$jobs/$name.log"; note="$jobs/.$name.note"
free_mb() { df -Pm "$1" 2>/dev/null | awk 'NR == 2 { print $4 }'; }

if [ "$after" != "-" ]; then
  echo "[after] waiting for: ${after//,/ }"
  IFS=',' read -r -a list <<< "$after"
  for n in "${list[@]}"; do
    gone=0
    while :; do
      if [ -f "$jobs/$n.done" ]; then
        line="$(cat "$jobs/$n.done" 2>/dev/null)"
        if [[ "$line" == "result=success code=exited status=0 "* || "$line" =~ ^[[:space:]]*0[[:space:]]*$ ]]; then break; fi
        echo "[after] $n did not succeed ($line): not starting"; echo "after-failed" > "$note"; exit 90
      fi
      case "$(systemctl --user is-active "$prefix-$n.service" 2>/dev/null || true)" in
        active|activating|deactivating|reloading|refreshing) gone=0; sleep "${AFTER_POLL:-5}" ;;
        *) gone=$((gone + 1))
           # give the other job's ExecStopPost a moment to write its flag before calling it lost
           if [ "$gone" -ge 4 ]; then
             echo "[after] $n: the unit is gone and no done flag appeared: not starting"; echo "after-failed" > "$note"; exit 90
           fi
           sleep 2 ;;
      esac
    done
    echo "[after] $n has finished"
  done
  echo "[after] starting: $*"
fi

attempt=0
while :; do
  attempt=$((attempt + 1))
  "$@" &
  child=$!
  n=0
  while kill -0 "$child" 2>/dev/null; do
    if [ "$n" -lt 20 ]; then sleep 0.5; else sleep 2; fi      # quick looks at first, so a short job ends promptly
    n=$((n + 1))
    { [ "$n" -ge 20 ] || [ $((n % 4)) -eq 0 ]; } || continue    # the checks below run about every two seconds
    if [ "$diskmin" -gt 0 ]; then
      for p in "$path1" "$path2"; do
        [ -n "$p" ] || continue
        f="$(free_mb "$p")"
        if [ -n "$f" ] && [ "$f" -lt "$diskmin" ]; then
          echo "[guard] only $f MB free on the filesystem of $p (minimum $diskmin MB): stopping the job before the disk is full"
          echo "disk-low" > "$note"; kill "$child" 2>/dev/null; exit 75
        fi
      done
    fi
    if [ "$logmax" -gt 0 ]; then
      s="$(stat -c %s "$log" 2>/dev/null || echo 0)"
      if [ "$s" -gt $((logmax * 1048576)) ]; then
        echo "[guard] this log has passed $logmax MB: stopping the job (a job that prints without end fills the disk)"
        echo "log-too-big" > "$note"; kill "$child" 2>/dev/null; exit 75
      fi
    fi
  done
  wait "$child"; rc=$?
  [ "$rc" -eq 0 ] && exit 0
  # 137 and 143 mean the command was killed or stopped (the memory cap, a stop from outside): not run again.
  if [ "$attempt" -le "$tries" ] && [ "$rc" -ne 137 ] && [ "$rc" -ne 143 ]; then
    echo "[guard] the command ended with status $rc; running it again in $rwait s (retry $attempt of $tries)"
    sleep "$rwait"
    continue
  fi
  break
done
if [ "$rc" -gt 128 ] && [ "$rc" -lt 193 ]; then
  sig="$(kill -l $((rc - 128)) 2>/dev/null || echo $((rc - 128)))"
  echo "[guard] the command was ended by signal $sig"
  # After a kill for memory, systemd stops this unit and records result=oom-kill: give it the moment it needs.
  [ "$rc" -eq 137 ] && sleep 3
  echo "died-of-$sig" > "$note"
fi
exit "$rc"
GUARDEOF
chmod +x "$GUARD"

PATHV="$PATH"
VENV_DIR="${VENV:-}"
[ -z "$VENV_DIR" ] && [ -d "$WORK/.venv/bin" ] && VENV_DIR="$WORK/.venv"
[ -n "$VENV_DIR" ] && PATHV="$VENV_DIR/bin:$PATH"

CPUQ="${CPUQ:-}"
if [ -z "$CPUQ" ]; then q=$(( $(nproc) * 25 )); [ "$q" -lt 100 ] && q=100; CPUQ="$q%"; fi
if ! [[ "$CPUQ" =~ ^[0-9]+%$ ]]; then echo "detached.sh: CPUQ '$CPUQ' is not a quota like 400%" >&2; exit 2; fi

CMD=("$@")
if [ "${INHIBIT:-0}" = 1 ]; then
  CMD=(systemd-inhibit --what=idle:sleep --who="$UNIT" --why="detached job $NAME" --mode=block "${CMD[@]}")
fi
AFTERLIST="-"
[ ${#AFTERS[@]} -gt 0 ] && AFTERLIST="$(IFS=,; echo "${AFTERS[*]}")"
FULL=(/bin/bash "$GUARD" "$JOBS" "$PREFIX" "$NAME" "$AFTERLIST" "$DISK_MIN" "$WORK" "$DISK2" "$LOG_MAX" "$RETRY" "$RETRY_WAIT" -- "${CMD[@]}")

EXTRA=()
[ -n "${MAXTIME:-}" ] && EXTRA+=(-p RuntimeMaxSec="$MAXTIME")

# systemd expands $VAR in a service's command line. From version 254 that can be switched off; before it, a
# dollar sign is doubled to keep it literal.
EXPAND=()
ver="$(systemctl --version | awk 'NR==1{print $2}')"
if [ "${ver%%.*}" -ge 254 ] 2>/dev/null; then EXPAND=(--expand-environment=no)
else for i in "${!FULL[@]}"; do FULL[$i]="${FULL[$i]//\$/\$\$}"; done
fi

{ printf 'started=%s unit=%s cap=%s cpu=%s dir=%s' "$(date -Is)" "$UNIT" "$MEM" "$CPUQ" "$WORK"
  [ ${#AFTERS[@]} -gt 0 ] && printf ' after=%s' "$AFTERLIST"
  [ "$RETRY" -gt 0 ] && printf ' retry=%s' "$RETRY"
  [ -n "${MAXTIME:-}" ] && printf ' maxtime=%s' "$MAXTIME"
  [ ${#ENVNAMES[@]} -gt 0 ] && printf ' env=%s' "$(IFS=,; echo "${ENVNAMES[*]}")"
  printf '\ncommand:'; printf ' %q' "$@"; printf '\n'
} > "$CMDF"

systemd-run --user --quiet --collect --unit="$UNIT" ${EXPAND[@]+"${EXPAND[@]}"} \
  -p MemoryMax="$MEM" -p MemorySwapMax="${SWAPMAX:-512M}" -p Nice=19 -p CPUWeight=20 -p IOWeight=20 \
  -p CPUQuota="$CPUQ" -p OOMScoreAdjust="$OOMADJ" -p WorkingDirectory="$WORK" \
  -p StandardOutput="append:$LOG" -p StandardError="append:$LOG" \
  -p "ExecStopPost=/bin/sh \"$POST\"" ${EXTRA[@]+"${EXTRA[@]}"} \
  --setenv=PATH="$PATHV" --setenv=HOME="$HOME" --setenv=PYTHONUNBUFFERED=1 ${ENVARGS[@]+"${ENVARGS[@]}"} \
  -- "${FULL[@]}"

note="cap $MEM, CPU $CPUQ, nice 19, OOM score $OOMADJ"
[ ${#AFTERS[@]} -gt 0 ] && note="$note, waits for ${AFTERS[*]}"
[ ${#ENVNAMES[@]} -gt 0 ] && note="$note, passes ${ENVNAMES[*]}"
[ "$RETRY" -gt 0 ] && note="$note, up to $RETRY retries"
[ "${INHIBIT:-0}" = 1 ] && note="$note, sleep inhibited"
[ -n "${MAXTIME:-}" ] && note="$note, stops after $MAXTIME"
[ "$DISK_MIN" -gt 0 ] && note="$note, stops under $DISK_MIN MB of free disk"
echo "started $UNIT  ($note)"
echo "log:  $LOG"
echo "done: $DONE"
