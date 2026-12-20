#!/usr/bin/env bash
# Set up the run folder of an unattended run, <project>/.unattended/<slug>/, with the state file, the job tools
# (pre-set for this run, so that they work from any directory and after a compaction) and the two auto-resume
# prompts; and register the run for the skill's hooks. It overwrites nothing that exists: run it again later
# (a resume, a newer skill version, a value you did not have the first time) and it only adds what is missing.
# REFRESH=1 also replaces the tool copies in lib/ and the wrappers, never the state file or the settings.
#
# Usage:  init.sh <project-folder> <slug> [options]
#   <slug>               short name of the run: lowercase letters, digits and "-", at most 24 characters
#                        (e.g. api-migration). One run folder per piece of work.
#   --title "<text>"     the run's title for prompts and reports (default: the slug)
#   --session <id>       this Claude Code session's id, for the hooks. The skill's text gives it; without the
#                        option, CLAUDE_CODE_SESSION_ID of the environment is used when there is one.
#   --main <id>          the desktop app's id of this session (local_…, from get_session with "self"), for the
#                        watchdog prompt. Without it, CLAUDE_CODE_HOST_SESSION_ID is used when there is one.
#   --limits "<labels>"  the usage windows that can stop this session, as get_usage labels them, for the
#                        watchdog prompt (e.g. "5-hour limit; Weekly · all models"). Leave out a window that
#                        counts another model than this session's: it does not stop this session.
#   --cpu <quota>        the run's default CPU quota per job or command; 400% = four cores (default: a quarter
#                        of the cores, at least 100%). The user's answer about their machine decides it.
#   --mem <cap>          the default memory cap of run.sh, e.g. 4G (default: an eighth of the RAM, 1G to 8G)
# Exit: 0 ready; 2 usage error, or a folder that cannot be used
set -uo pipefail
usage() { awk 'NR > 1 && /^set -uo pipefail/ { exit } NR > 1' "$0" >&2; }
[ $# -ge 2 ] || { usage; exit 2; }
SRC="$(cd "$(dirname "$0")" && pwd)"
ASSETS="$(dirname "$SRC")/assets"
PROJ_ARG="$1"; SLUG="$2"; shift 2
TITLE=""; SID="${CLAUDE_CODE_SESSION_ID:-}"; MAIN="${CLAUDE_CODE_HOST_SESSION_ID:-}"; MAIN_OPT=""; LIMITS=""; CPU=""; MEMCAP=""
value() {   # an option's value: empty when it is missing or is the next option
  if [ $# -ge 2 ] && [[ "$2" != --* ]]; then printf '%s' "$2"; fi
}
while [ $# -gt 0 ]; do
  opt="$1"; val="$(value "$@")"
  case "$opt" in
    --title|--session|--main|--limits|--cpu|--mem) ;;
    *) echo "init.sh: unknown option '$opt'" >&2; usage; exit 2 ;;
  esac
  if [ -n "$val" ]; then shift 2; else shift; fi
  case "$opt" in
    --title) TITLE="$val" ;;
    --session) [ -n "$val" ] && SID="$val" ;;      # an empty value (an id that was not filled in) changes nothing
    --main) MAIN_OPT="$val" ;;
    --limits) LIMITS="$val" ;;
    --cpu) CPU="$val" ;;
    --mem) MEMCAP="$val" ;;
  esac
done
if ! [[ "$SLUG" =~ ^[a-z0-9][a-z0-9-]{0,23}$ ]]; then
  echo "init.sh: the slug '$SLUG' must be lowercase letters, digits and '-', at most 24 characters, e.g. api-migration" >&2; exit 2
fi
okid() { [[ "$1" =~ ^[A-Za-z0-9_.-]+$ ]]; }
if [ -n "$SID" ] && ! okid "$SID"; then echo "init.sh: '$SID' does not look like a session id; leaving the hooks unregistered" >&2; SID=""; fi
if [ -n "$CPU" ] && ! [[ "$CPU" =~ ^[0-9]+%$ ]]; then echo "init.sh: --cpu '$CPU' is not a quota like 400%" >&2; exit 2; fi
if [ -n "$MEMCAP" ] && ! [[ "$MEMCAP" =~ ^[0-9]+(\.[0-9]+)?[KMGT]?$ ]]; then echo "init.sh: --mem '$MEMCAP' is not a size like 2500M or 4G" >&2; exit 2; fi
PROJECT="$(cd "$PROJ_ARG" 2>/dev/null && pwd -P)" || { echo "init.sh: '$PROJ_ARG' is not a folder" >&2; exit 2; }
RUN="$PROJECT/.unattended/$SLUG"
case "$RUN" in
  *[\'\"\\\$\`]*|*$'\n'*)
    echo "init.sh: the path '$RUN' contains a quote, a backslash, a dollar sign, a backquote or a line break." >&2
    echo "  The job tools cannot work under such a path: use a project folder without these characters." >&2
    exit 2 ;;
esac
# What an earlier call was given is kept in the run folder, so that a later call (REFRESH=1, or one that only
# adds a value) does not lose it.
stored() { sed -n "s/^$1=//p" "$RUN/.init" 2>/dev/null | head -n 1; }
[ -n "$TITLE" ] || TITLE="$(stored title)"
[ -n "$TITLE" ] || TITLE="$SLUG"
[ -n "$MAIN_OPT" ] && MAIN="$MAIN_OPT"
[ -n "$MAIN_OPT" ] || { m="$(stored main)"; [ -n "$m" ] && MAIN="$m"; }
[ -n "$LIMITS" ] || LIMITS="$(stored limits)"
TITLE="${TITLE//$'\n'/ }"; TITLE="${TITLE//\"/\'}"       # the prompts put the title in double quotes
LIMITS="${LIMITS//$'\n'/ }"
if [ -n "$MAIN" ] && ! okid "$MAIN"; then echo "init.sh: '$MAIN' does not look like a session id; leaving the watchdog prompt's blank" >&2; MAIN=""; fi
if command -v sha1sum >/dev/null 2>&1; then H="$(printf '%s' "$RUN" | sha1sum | cut -c1-4)"
else H="$(printf '%s' "$RUN" | cksum | awk '{ printf "%04x", $1 % 65536 }')"; fi
PREFIX="ua-$SLUG-$H"
NOW="$(date '+%Y-%m-%d %H:%M')"
# Minutes for the two schedules, spread by the run's hash so that several runs do not fire together, and off
# :00 and :30, when everybody's schedules fire.
M1=$(( 1 + 16#$H % 29 )); M2=$(( M1 + 30 )); WMIN=$(( M1 + 16 )); [ "$WMIN" = 30 ] && WMIN=33
CRON="$M1,$M2"

mkdir -p "$RUN/lib" "$RUN/jobs" "$RUN/scripts" 2>/dev/null || { echo "init.sh: cannot create $RUN" >&2; exit 2; }
made=(); kept=()
printf 'title=%s\nmain=%s\nlimits=%s\n' "$TITLE" "$MAIN" "$LIMITS" > "$RUN/.init.tmp.$$" && mv -f "$RUN/.init.tmp.$$" "$RUN/.init"
# The run folder is session state (logs, flags, the state file): keep it out of git, without touching any
# file of the repository itself.
if [ ! -e "$PROJECT/.unattended/.gitignore" ]; then
  printf '# Run state of the unattended skill (state files, job logs and flags). Kept out of git by this file.\n*\n' \
    > "$PROJECT/.unattended/.gitignore"
fi

put() {   # <source> <target>: copy when the target is missing, or with REFRESH=1 when it differs
  if [ ! -e "$2" ] || { [ "${REFRESH:-0}" = 1 ] && ! cmp -s "$1" "$2"; }; then
    cp -f "$1" "$2.tmp.$$" && chmod 755 "$2.tmp.$$" && mv -f "$2.tmp.$$" "$2" || { echo "init.sh: cannot write $2" >&2; exit 2; }
  fi
}
for s in detached.sh capped.sh watch_job.sh jobs.sh budget.sh stop.sh go.sh hook.sh relaunch.sh; do
  [ -f "$SRC/$s" ] || { echo "init.sh: $SRC/$s is missing: the skill folder is incomplete" >&2; exit 2; }
  put "$SRC/$s" "$RUN/lib/$s"
done

if [ ! -e "$RUN/settings" ]; then
  if [ -z "$CPU" ]; then q=$(( $(nproc) * 25 )); [ "$q" -lt 100 ] && q=100; CPU="$q%"; fi
  if [ -z "$MEMCAP" ]; then
    MEMCAP="$(awk '/^MemTotal:/ { m = int($2 / 1024 / 8); if (m < 1024) m = 1024; if (m > 8192) m = 8192; print m "M" }' /proc/meminfo 2>/dev/null)"
    MEMCAP="${MEMCAP:-2048M}"
  fi
  cat > "$RUN/settings" <<EOF
# Settings of this unattended run: NAME=value, one per line. The tools in this folder read them at every call,
# and a value set in front of a call (CPUQ=200% job.sh ...) wins over the one here.
# They are the user's share of the machine. Change one when the user changes it; do not raise one unasked.
CPUQ=$CPU
MEM=$MEMCAP
DISK_MIN=2048
# CPUQ      CPU quota of each job or command that names none (100% = one core). What the user feels is the sum
#           over everything that runs at once.
# MEM       memory cap of run.sh when it names none. Jobs name their cap at each launch (job.sh <name> <cap>).
# DISK_MIN  megabytes of disk that must stay free: under it, jobs are not started and running ones are stopped.
EOF
  made+=("settings")
else
  kept+=("settings")
  { [ -n "$CPU" ] || [ -n "$MEMCAP" ]; } && echo "note: $RUN/settings exists, so --cpu and --mem were not applied; edit that file to change them"
fi

wrapper() {   # <file> <purpose>: the body comes on stdin
  local f="$RUN/$1"
  if [ -e "$f" ] && [ "${REFRESH:-0}" != 1 ]; then cat > /dev/null; return 0; fi
  { printf '#!/usr/bin/env bash\n# %s\n' "$2"
    printf '# Written by the unattended skill (init.sh) for the run in this folder. The tools and their options: lib/.\n'
    printf "RUN='%s'; PROJECT='%s'\n" "$RUN" "$PROJECT"
    printf "export UNIT_PREFIX='%s' JOBS_DIR=\"\$RUN/jobs\"\n" "$PREFIX"
    cat <<'EOF'
if [ -r "$RUN/settings" ]; then
  while IFS='=' read -r k v; do
    case "$k" in
      CPUQ|MEM|DISK_MIN)
        v="${v%%#*}"; v="${v//[[:space:]]/}"
        if [ -n "$v" ] && [ -z "${!k:-}" ]; then export "$k=$v"; fi ;;
    esac
  done < "$RUN/settings"
fi
EOF
    cat
  } > "$f.tmp.$$" && chmod 755 "$f.tmp.$$" && mv -f "$f.tmp.$$" "$f" || { echo "init.sh: cannot write $f" >&2; exit 2; }
}

wrapper job.sh "Start a long or heavy job of this run: detached, memory-capped, low priority, logged." <<'EOF'
# Usage: job.sh <name> <mem-cap> -- <command> [args...]        e.g.  job.sh build 3G -- make -j4 all
# The job runs in the project folder (DIR=<folder> for another one), so relative paths in the command start
# there. Arm "watch.sh <name>" right after it, as a Bash call of its own with run_in_background.
# Options go in front (RETRY=2 MAXTIME=6h job.sh ...): AFTER, RETRY, MAXTIME, INHIBIT, JOB_ENV, CPUQ, DIR, VENV,
# LOG_MAX and the rest are described at the top of lib/detached.sh.
export DIR="${DIR:-$PROJECT}"
exec "$RUN/lib/detached.sh" "$@"
EOF
wrapper watch.sh "Wait until jobs of this run end, then print how each ended and the end of its log." <<'EOF'
# Usage: watch.sh <name> [<name>...] [max-hours]
# Run it as a Bash call of its own with run_in_background, never with "&": you are woken when it exits.
# Exit: 0 all succeeded; 1 one failed; 3 one vanished; 4 still running after max-hours; 5 stalled (STALL_MIN).
: > "$RUN/.used-watch" 2>/dev/null
exec "$RUN/lib/watch_job.sh" "$@"
EOF
wrapper run.sh "Run one command in a memory-capped scope of its own, in the foreground." <<'EOF'
# Usage: run.sh <command> [args...]        e.g.  run.sh python tools/check.py        MEM=6G run.sh npm test
# For every command that runs a program: a test, a build, a script, an installer. It keeps the current
# directory and returns the command's exit status (137: killed, as a rule by the memory cap).
# Work of more than about two minutes or about 1 GB belongs in job.sh.
: > "$RUN/.used-run" 2>/dev/null
exec "$RUN/lib/capped.sh" "$@"
EOF
wrapper jobs.sh "Show this run's jobs: running units with memory and last log line, capped commands, done flags." <<'EOF'
exec "$RUN/lib/jobs.sh" "$@"
EOF
wrapper budget.sh "Measure what the machine can spare right now: cores, load, RAM, GPU, disk, other runs." <<'EOF'
cd "$PROJECT" 2>/dev/null || true
exec "$RUN/lib/budget.sh" "$@"
EOF
wrapper stop.sh "Stop jobs of this run by name (stop.sh <name>...), or all of them (stop.sh --all). Nothing else." <<'EOF'
exec "$RUN/lib/stop.sh" "$@"
EOF
wrapper go.sh "Record the commitment (the user can go) after checking the setup: go.sh --wake (background), then go.sh; also --check, --force, --reopen." <<'EOF'
export RUN_DIR="$RUN"
exec "$RUN/lib/go.sh" "$@"
EOF
wrapper relaunch.sh "Reopen the Claude app if it closes while this run is open (only with the user's yes): relaunch.sh on | off | status | try." <<'EOF'
# The rules it follows, and what it does not cover, are at the top of lib/relaunch.sh.
export RUN_DIR="$RUN"
exec "$RUN/lib/relaunch.sh" "$@"
EOF
wrapper log.sh "Append a line to the log at the end of STATE.md, stamped with the time from the clock." <<'EOF'
# Usage: log.sh "<text>"        Also refreshes STATE.md.bak, the copy a resume falls back on.
F="$RUN/STATE.md"
[ $# -ge 1 ] || { echo 'usage: log.sh "<text>"' >&2; exit 2; }
if [ ! -s "$F" ]; then
  echo "log.sh: $F is missing or empty; nothing logged." >&2
  [ -s "$F.bak" ] && echo "  Restore the last good copy first: cp '$F.bak' '$F'" >&2
  exit 1
fi
[ -n "$(tail -c 1 "$F")" ] && echo >> "$F"
printf -- '- %s %s\n' "$(date '+%Y-%m-%d %H:%M')" "$*" >> "$F" || { echo "log.sh: could not write to $F (is the disk full?)" >&2; exit 1; }
if grep -q '^STATUS:' "$F" && grep -q '^## Log' "$F"; then
  cp -f "$F" "$F.bak.tmp" 2>/dev/null && mv -f "$F.bak.tmp" "$F.bak"
else
  echo "log.sh: note: $F has no STATUS line or no '## Log' section any more; STATE.md.bak was left as it is. Compare the two." >&2
fi
exit 0
EOF
wrapper resume.sh "First step of every resume: register this session for the hooks, check the state file, show where the run stands." <<'EOF'
# Usage: resume.sh [<session id>]
#   With the id, as the skill's text gives it right after the skill was invoked: the session is registered.
#   Without, as the scheduled check calls it: it also tells whether the skill's hooks are still active.
F="$RUN/STATE.md"
BASE="${XDG_STATE_HOME:-$HOME/.local/state}/claude-unattended"
sid="${1:-${CLAUDE_CODE_SESSION_ID:-}}"
mkdir -p "$BASE/runs" 2>/dev/null
REG="$BASE/runs/$UNIT_PREFIX"
[ -f "$REG" ] || printf 'dir=%s\nproject=%s\nstarted=%s\n' "$RUN" "$PROJECT" "$(date '+%Y-%m-%d %H:%M')" > "$REG" 2>/dev/null
if [ ! -x "$BASE/hook.sh" ] && [ -f "$RUN/lib/hook.sh" ]; then cp -f "$RUN/lib/hook.sh" "$BASE/hook.sh" 2>/dev/null && chmod 755 "$BASE/hook.sh"; fi
if [[ "$sid" =~ ^[A-Za-z0-9_.-]+$ ]]; then
  if ! grep -q -x "session=$sid" "$REG" 2>/dev/null; then
    echo "session=$sid" >> "$REG" && echo "registered session $sid for this run's hooks"
  fi
else
  echo "note: no session id given and none in the environment: the hooks stay as they were"
fi
# Claude Code drops a skill's hooks when the app or the session restarts. Every end of a turn runs the stop
# hook, which leaves a mark; no mark since the previous check means the hooks are gone.
now="$(date +%s)"; prev="$(cat "$RUN/.resume-seen" 2>/dev/null)"; echo "$now" > "$RUN/.resume-seen" 2>/dev/null
if [ $# -ge 1 ]; then
  : > "$RUN/.hook-seen" 2>/dev/null
elif [[ "$prev" =~ ^[0-9]+$ ]] && [ $((now - prev)) -gt 300 ]; then
  seen="$(stat -c %Y "$RUN/.hook-seen" 2>/dev/null || echo 0)"
  if [ "$seen" -lt "$prev" ]; then
    echo "NOTE: the unattended skill's hooks do not seem to be active in this session: none has run since the last check (a restart of the app or of the session removes them). Invoke the unattended skill again with the argument \"resume\" to bring them back. If you invoked it earlier in this same turn, ignore this note."
  fi
fi
if grep -q -x 'relaunch=on' "$REG" 2>/dev/null && ! grep -q -E '^STATUS:[[:space:]]*(DONE|STOPPED)' "$F" 2>/dev/null &&
   ! systemctl --user is-active --quiet "${RELAUNCH_UNIT:-claude-unattended-relaunch}.timer" 2>/dev/null; then
  echo "NOTE: this run asked for the app to be reopened when it closes, but the checker is not running (a logout or a reboot ends it). Start it again: $RUN/relaunch.sh on"
fi
if [ -e "$RUN/.line-owed" ] && grep -q '^COMMITMENT: made' "$F" 2>/dev/null; then
  echo "NOTE: the commitment is recorded, but no turn has ended with the line yet, so the user may not have seen it. End this turn with one message whose last line is exactly: **YOU CAN GO NOW. I HAVE EVERYTHING I NEED AND WILL NOT STOP TO ASK OR WAIT FOR YOU.**"
fi
if [ ! -s "$F" ] && [ -s "$F.bak" ]; then
  cp -f "$F.bak" "$F" && echo "NOTE: STATE.md was missing or empty and was restored from STATE.md.bak. Its last changes may be lost: check the job flags and the files of the work against it."
fi
if [ ! -s "$F" ]; then echo "resume.sh: $F is missing or empty, and there is no backup. Rebuild it from what the project and $RUN/jobs show." >&2; exit 1; fi
if grep -q '^STATUS:' "$F" && grep -q '^## Log' "$F"; then
  cp -f "$F" "$F.bak.tmp" 2>/dev/null && mv -f "$F.bak.tmp" "$F.bak"
else
  echo "NOTE: STATE.md has no STATUS line or no '## Log' section: it may have been cut off. Compare it with STATE.md.bak before going on."
fi
section() { awk -v h="$1" '$0 == h { p = 1; print; next } /^## / { p = 0 } p && NF' "$F"; }
echo "== now: $(date '+%Y-%m-%d %H:%M %Z')    state file: $F"
awk '/^Rules of this run/ || /^## / { exit } NF' "$F" | cut -c1-600
section "## The user's later instructions (word for word, with the time)"
section "## Jobs in flight"
section "## Helpers in flight"
section "## Next step"
echo "## Log (last lines)"
awk '/^## Log/ { p = 1; next } p && /^- /' "$F" | tail -n 8
if [ -s "$RUN/relaunch.log" ]; then echo "== app relauncher (last lines of relaunch.log)"; tail -n 3 "$RUN/relaunch.log"; fi
echo "== jobs"
"$RUN/lib/jobs.sh"
echo "== machine"
cd "$PROJECT" 2>/dev/null || true
"$RUN/lib/budget.sh"
EOF

shopt -u patsub_replacement 2>/dev/null || true      # bash 5.2: keep "&" in a title or a path literal
MAINTXT="${MAIN:-<TODO the local_… id from get_session with \"self\", or \"unknown\">}"
fill() {   # stdin to stdout, with the @NAME@ marks replaced
  local t; t="$(cat; printf x)"; t="${t%x}"
  t="${t//@TITLE@/$TITLE}"; t="${t//@RUN@/$RUN}"; t="${t//@PROJECT@/$PROJECT}"; t="${t//@PREFIX@/$PREFIX}"
  t="${t//@DATE@/$NOW}"; t="${t//@CRON@/$CRON}"; t="${t//@WMIN@/$WMIN}"; t="${t//@MAIN@/$MAINTXT}"
  printf '%s' "$t"
}
between() { awk '/^---[[:space:]]*$/ { n++; next } n == 1' "$1"; }   # the text between a file's first two --- lines
for a in STATE_template.md resume_prompt.md watchdog_task.md; do
  [ -f "$ASSETS/$a" ] || { echo "init.sh: $ASSETS/$a is missing: the skill folder is incomplete" >&2; exit 2; }
done
if [ ! -e "$RUN/STATE.md" ]; then
  fill < "$ASSETS/STATE_template.md" > "$RUN/STATE.md.tmp.$$" && mv -f "$RUN/STATE.md.tmp.$$" "$RUN/STATE.md" || { echo "init.sh: cannot write $RUN/STATE.md" >&2; exit 2; }
  made+=("STATE.md")
else
  kept+=("STATE.md")
fi
if [ ! -e "$RUN/resume_prompt.txt" ] || [ "${REFRESH:-0}" = 1 ]; then
  between "$ASSETS/resume_prompt.md" | fill > "$RUN/resume_prompt.txt"
fi
if [ ! -e "$RUN/watchdog_prompt.txt" ] || [ "${REFRESH:-0}" = 1 ]; then
  between "$ASSETS/watchdog_task.md" | fill > "$RUN/watchdog_prompt.txt"
fi
# Fill the watchdog prompt's blanks as soon as their values are known (also on a later call).
blank() {   # <mark> <value>
  [ -n "$2" ] && grep -q -F "$1" "$RUN/watchdog_prompt.txt" || return 0
  local t; t="$(cat "$RUN/watchdog_prompt.txt"; printf x)"; t="${t%x}"
  printf '%s' "${t//"$1"/$2}" > "$RUN/watchdog_prompt.txt.tmp.$$" && mv -f "$RUN/watchdog_prompt.txt.tmp.$$" "$RUN/watchdog_prompt.txt"
}
blank '<MAIN_SESSION_ID>' "$MAIN"
blank '<LIMIT_WINDOWS>' "$LIMITS"
left=""
grep -q -F '<MAIN_SESSION_ID>' "$RUN/watchdog_prompt.txt" && left="$left <MAIN_SESSION_ID> (init.sh ... --main <id>)"
grep -q -F '<LIMIT_WINDOWS>' "$RUN/watchdog_prompt.txt" && left="$left <LIMIT_WINDOWS> (init.sh ... --limits \"<labels>\")"

# The registry tells the hooks which session belongs to which run, and tells other runs that this one exists.
BASE="${XDG_STATE_HOME:-$HOME/.local/state}/claude-unattended"
hooks="not installed"
if mkdir -p "$BASE/runs" 2>/dev/null; then
  if [ ! -e "$BASE/hook.sh" ] || ! cmp -s "$SRC/hook.sh" "$BASE/hook.sh"; then
    cp -f "$SRC/hook.sh" "$BASE/hook.sh.tmp.$$" && chmod 755 "$BASE/hook.sh.tmp.$$" && mv -f "$BASE/hook.sh.tmp.$$" "$BASE/hook.sh"
  fi
  for f in "$BASE/runs"/*; do      # forget runs whose folder is gone
    [ -f "$f" ] || continue
    d="$(sed -n 's/^dir=//p' "$f" | head -n 1)"
    if [ -n "$d" ] && [ ! -d "$d" ]; then rm -f "$f"; fi
  done
  REG="$BASE/runs/$PREFIX"
  [ -f "$REG" ] || printf 'dir=%s\nproject=%s\nstarted=%s\n' "$RUN" "$PROJECT" "$NOW" > "$REG"
  if [ -n "$SID" ]; then
    grep -q -x "session=$SID" "$REG" 2>/dev/null || echo "session=$SID" >> "$REG"
    hooks="registered for session $SID"
  else
    hooks="NOT registered: no session id (give it with --session <id>, or run $RUN/resume.sh <id>)"
  fi
else
  hooks="NOT installed: cannot write to $BASE"
fi

echo "run folder: $RUN"
echo "  units: $PREFIX-*    made now: ${made[*]:-nothing}    kept as they were: ${kept[*]:-nothing}"
echo "  tools: job.sh watch.sh jobs.sh budget.sh run.sh stop.sh log.sh go.sh resume.sh relaunch.sh   (the folder scripts/ is for job scripts of your own)"
echo "  settings: $(grep -E '^(CPUQ|MEM|DISK_MIN)=' "$RUN/settings" | tr '\n' ' ')  (the user's share of the machine; $RUN/settings)"
echo "  hooks: $hooks"
echo "  auto-resume, layer 1: CronCreate with cron \"$CRON * * * *\", recurring, prompt = the text of $RUN/resume_prompt.txt"
echo "  auto-resume, layer 2: watchdog task with cronExpression \"$WMIN * * * *\", prompt = the text of $RUN/watchdog_prompt.txt${left:+   BLANKS LEFT:$left}"
if ! command -v systemd-run >/dev/null 2>&1 || ! systemctl --user show-environment >/dev/null 2>&1; then
  echo "  WARNING: systemd user services are not available here, so job.sh and run.sh will refuse to run."
  echo "           Read 'Without systemd' in the skill's references/jobs-and-machine.md before starting any work."
fi
st="$(sed -n 's/^STATUS:[[:space:]]*\([A-Za-z]*\).*/\1/p' "$RUN/STATE.md" 2>/dev/null | head -n 1)"
case "$st" in
  DONE|STOPPED) echo "  NOTE: the state file here says STATUS: $st. For new work, use another slug; to take this run up again, set STATUS back to WORKING." ;;
esac
todo="$(grep -c '<TODO' "$RUN/STATE.md" 2>/dev/null || true)"
if [ "${todo:-0}" -gt 0 ]; then echo "  next: fill every part of STATE.md marked <TODO ...> ($todo lines); go.sh refuses the commitment while one is left. The other <...> prompts are filled as their facts arrive."; fi
exit 0
