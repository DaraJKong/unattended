#!/usr/bin/env bash
# Reopen the Claude desktop app when it closes or crashes while an unattended run is open, so that the run's
# watchdog task (auto-resume layer 2) can bring the session back. Optional, and only with the user's yes: it
# starts a program on their desktop without them.
#
# Usage, through the run folder's relaunch.sh (which sets RUN_DIR and UNIT_PREFIX):
#   relaunch.sh on       record how the running app was started, mark this run, and start the checker (one
#                        systemd user timer for all runs). Call it from a session inside the app.
#   relaunch.sh off      unmark this run. The checker ends by itself when no open run wants it.
#   relaunch.sh status   whether it can work here, what is recorded, whether the checker runs, its last log lines
#   relaunch.sh try      start the app now exactly as the checker would. With the app running, a single-instance
#                        app (the Claude desktop app is one) only brings its window to the front.
#   relaunch.sh tick     one check; the timer calls this, from the copy in the state folder
# What the checker does, every two minutes, while a run that asked for it is open (STATUS not DONE or STOPPED):
# when the app's main process is gone at two checks in a row, it starts the app again the way it was started:
# the same command line, as a systemd user service or scope like the one the desktop made for it. So the app is
# open again two to four minutes after it closed, and the watchdog task restarts the session at its next check.
# It holds back when the app closed again within ten minutes of being reopened (taken as the user's wish, or as
# a crash at start: the app then stays closed until someone starts it by hand), and after three reopenings
# within an hour. It never stops or kills anything.
# Not covered: a reboot or a logout (the timer is a transient unit and ends with the user's session), an app
# that hangs without exiting, and an app packaged as flatpak, snap or AppImage (how it was started cannot be
# read from the running process).
#   APP_PID                the app's main process, instead of finding it among this shell's ancestors (tests)
#   RELAUNCH_UNIT          name of the timer and its service (default claude-unattended-relaunch)
#   RELAUNCH_EVERY         seconds between checks (default 120)
#   RELAUNCH_QUIET         seconds after a reopening within which a new closing means "leave it closed" (600)
#   RELAUNCH_MAX_PER_HOUR  reopenings allowed within an hour (default 3)
# Exit: 0 done; 2 usage error; 3 cannot work here (the reason is printed)
set -uo pipefail
mode="${1:-}"
UNIT="${RELAUNCH_UNIT:-claude-unattended-relaunch}"
EVERY="${RELAUNCH_EVERY:-120}"
QUIET="${RELAUNCH_QUIET:-600}"
MAXH="${RELAUNCH_MAX_PER_HOUR:-3}"
if [ "$mode" = "tick" ]; then BASE="$(cd "$(dirname "$0")" && pwd)"
else BASE="${XDG_STATE_HOME:-$HOME/.local/state}/claude-unattended"; fi
REG="$BASE/runs"
LOG="$BASE/relaunch.log"
usage() { awk 'NR > 1 && /^set -uo pipefail/ { exit } NR > 1' "$0" >&2; }

wanting() {   # the run folders that want the app reopened: marked, and not ended
  local f d s
  for f in "$REG"/*; do
    [ -f "$f" ] || continue
    grep -q -x 'relaunch=on' "$f" 2>/dev/null || continue
    d="$(sed -n 's/^dir=//p' "$f" | head -n 1)"
    [ -n "$d" ] && [ -r "$d/STATE.md" ] || continue
    s="$(sed -n 's/^STATUS:[[:space:]]*\([A-Za-z]*\).*/\1/p' "$d/STATE.md" | head -n 1)"
    case "$s" in DONE|STOPPED) continue ;; esac
    printf '%s\n' "$d"
  done
}
say() {   # one line to the checker's log and to relaunch.log of every run that wants it
  local line d
  line="$(date '+%Y-%m-%d %H:%M:%S') $*"
  printf '%s\n' "$line" >> "$LOG" 2>/dev/null
  while IFS= read -r d; do
    [ -n "$d" ] && printf '%s\n' "$line" >> "$d/relaunch.log" 2>/dev/null
  done < <(wanting)
  if [ "$(wc -l < "$LOG" 2>/dev/null || echo 0)" -gt 400 ]; then tail -n 200 "$LOG" > "$LOG.tmp" 2>/dev/null && mv -f "$LOG.tmp" "$LOG"; fi
}
fact() { sed -n "s/^$1=//p" "$BASE/app" 2>/dev/null | head -n 1; }
is_helper() {   # <pid>: one of an Electron app's helper processes (zygote, gpu, renderer, utility). They carry
  # --type=... and may have rewritten their command line into one string, so look for it anywhere.
  tr '\0' ' ' < "/proc/$1/cmdline" 2>/dev/null | grep -q -- ' --type='
}
main_pids() {   # <program>: this user's processes running it, without the app's helper processes
  local exe="$1" pat l p
  [ -n "$exe" ] || return 0
  pat="$(printf '%s' "$exe" | sed 's/[][*?\\]/\\&/g')"
  find /proc -maxdepth 2 -name exe \( -lname "$pat" -o -lname "$pat (deleted)" \) 2>/dev/null | while IFS= read -r l; do
    p="${l#/proc/}"; p="${p%/exe}"
    [[ "$p" =~ ^[0-9]+$ ]] && [ -O "/proc/$p" ] || continue
    is_helper "$p" && continue
    printf '%s\n' "$p"
  done
}
app_running() { [ -n "$(main_pids "$(fact exe)" | head -n 1)" ]; }
seen_working() {   # whether a reopening has ever happened for real with this state folder
  if [ -s "$BASE/relaunch.ok" ]; then echo "reopened the app on this machine before: $(wc -l < "$BASE/relaunch.ok") time(s), last $(tail -n 1 "$BASE/relaunch.ok")"
  else echo "has not reopened the app on this machine yet: a real closing is untested here, so say that in the note before the line"; fi
}
find_app() {   # sets pid and exe to the app's main process and returns 0; or sets WHY and returns 3
  local p q c qexe
  pid="${APP_PID:-}"; exe=""; WHY=""
  if [ -z "$pid" ]; then
    if [ "${CLAUDE_CODE_ENTRYPOINT:-}" != "claude-desktop" ]; then
      WHY="this session does not run inside the Claude desktop app (CLAUDE_CODE_ENTRYPOINT is '${CLAUDE_CODE_ENTRYPOINT:-unset}'), so there is no app to reopen"; return 3
    fi
    # The app's main process: the nearest ancestor of this shell that has, as a child, a helper process of its
    # own program. (Not "the topmost ancestor": an app started from a terminal or a launcher has others above it.)
    p=$$
    while :; do
      q="$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')"
      [[ "$q" =~ ^[0-9]+$ ]] && [ "$q" -gt 1 ] || break
      qexe="$(readlink "/proc/$q/exe" 2>/dev/null)"
      if [ -n "$qexe" ] && ! is_helper "$q"; then
        for c in $(pgrep -P "$q" 2>/dev/null); do
          if [ "$(readlink "/proc/$c/exe" 2>/dev/null)" = "$qexe" ] && is_helper "$c"; then pid="$q"; break 2; fi
        done
      fi
      p="$q"
    done
    [ -n "$pid" ] || { WHY="none of this shell's ancestors looks like the app's main process"; return 3; }
  fi
  [[ "$pid" =~ ^[0-9]+$ ]] && [ -d "/proc/$pid" ] || { WHY="process '$pid' does not exist"; return 3; }
  exe="$(readlink "/proc/$pid/exe" 2>/dev/null)"; exe="${exe% (deleted)}"      # "(deleted)": the program was updated while it runs
  [ -n "$exe" ] || { WHY="cannot read which program process $pid runs"; return 3; }
  case "$exe" in
    /tmp/.mount_*|/snap/*|/app/*|*/bwrap|*/flatpak*)
      WHY="the app runs from '$exe' (an AppImage, snap or flatpak): how it was started cannot be read from the running process, so this tool cannot reopen it"; return 3 ;;
  esac
  return 0
}
have_systemd() { command -v systemd-run >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; }
checker_active() { systemctl --user is-active --quiet "$UNIT.timer" 2>/dev/null; }

start_app() {   # start the app the way it was recorded. Prints the new unit's name; returns systemd-run's status.
  local method unitbase slice wd ts unit rc args=() opts=()
  [ -s "$BASE/app.argv" ] || { echo "no start command is recorded" >&2; return 9; }
  mapfile -t args < "$BASE/app.argv"
  method="$(fact method)"; unitbase="$(fact unitbase)"; slice="$(fact slice)"; wd="$(fact workdir)"; ts="$(date +%s)"
  [ -n "$unitbase" ] || unitbase="app-claude-unattended"
  if [ "$method" = "service" ]; then
    case "$(fact unit)" in *@*) unit="$unitbase@relaunch$ts.service" ;; *) unit="$unitbase-relaunch$ts.service" ;; esac
    opts=(--user --collect --quiet --unit="$unit" --service-type=exec)
    [ -n "$slice" ] && opts+=(--slice="$slice")
    [ -n "$wd" ] && [ -d "$wd" ] && opts+=(--working-directory="$wd")
    rc=1
    if [ "$(fact exittype)" = "cgroup" ]; then
      systemd-run "${opts[@]}" -p ExitType=cgroup -- "${args[@]}" >/dev/null 2>>"$BASE/relaunch.err"; rc=$?
    fi
    if [ "$rc" != 0 ]; then systemd-run "${opts[@]}" -- "${args[@]}" >/dev/null 2>>"$BASE/relaunch.err"; rc=$?; fi
  else
    # A scope takes its environment from the caller: here the user service manager's, which a desktop session
    # fills with its display and session variables. What systemd set for the checker itself is left out, and
    # the app's own output is dropped (only systemd-run's errors go to relaunch.err).
    unit="$unitbase-relaunch$ts.scope"
    opts=(--user --scope --collect --quiet --unit="$unit")
    [ -n "$slice" ] && opts+=(--slice="$slice")
    ( [ -n "$wd" ] && [ -d "$wd" ] && cd "$wd"
      exec systemd-run "${opts[@]}" -- env -u INVOCATION_ID -u JOURNAL_STREAM -u SYSTEMD_EXEC_PID -u MANAGERPID \
        -u NOTIFY_SOCKET -u MEMORY_PRESSURE_WATCH -u MEMORY_PRESSURE_WRITE \
        setsid -f bash -c 'exec "$@" >/dev/null 2>&1' relaunch "${args[@]}" </dev/null >/dev/null 2>>"$BASE/relaunch.err" )
    rc=$?
  fi
  printf '%s\n' "$unit"
  return "$rc"
}

case "$mode" in
  tick)
    mapfile -t runs < <(wanting)
    if [ "${#runs[@]}" -eq 0 ]; then
      printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "no open run wants the app reopened any more: the checker ends" >> "$LOG" 2>/dev/null
      rm -f "$BASE/relaunch.absent" "$BASE/relaunch.quiet"
      systemctl --user stop "$UNIT.timer" 2>/dev/null
      exit 0
    fi
    [ -s "$BASE/app" ] || exit 0
    now="$(date +%s)"
    if app_running; then
      if [ -e "$BASE/relaunch.quiet" ]; then rm -f "$BASE/relaunch.quiet"; say "the app is running again: it will be reopened again if it closes"; fi
      rm -f "$BASE/relaunch.absent" "$BASE/relaunch.limit"
      exit 0
    fi
    [ -e "$BASE/relaunch.quiet" ] && exit 0
    if [ ! -s "$BASE/relaunch.absent" ]; then echo "$now" > "$BASE/relaunch.absent"; exit 0; fi     # first sighting: look once more
    since="$(head -n 1 "$BASE/relaunch.absent")"; [[ "$since" =~ ^[0-9]+$ ]] || since="$now"
    last="$(tail -n 1 "$BASE/relaunch.times" 2>/dev/null)"
    if [[ "$last" =~ ^[0-9]+$ ]] && [ $((since - last)) -lt "$QUIET" ]; then
      : > "$BASE/relaunch.quiet"
      say "the app closed again within $((QUIET / 60)) minutes of being reopened: taken as the user's wish, or as a crash at start. It stays closed until someone starts it by hand."
      exit 0
    fi
    recent=0
    [ -f "$BASE/relaunch.times" ] && recent="$(awk -v now="$now" '$1 + 3600 > now { n++ } END { print n + 0 }' "$BASE/relaunch.times" 2>/dev/null)"
    if [ "${recent:-0}" -ge "$MAXH" ]; then
      if [ ! -e "$BASE/relaunch.limit" ]; then : > "$BASE/relaunch.limit"; say "the app is closed, and it was reopened $recent times within the last hour: not reopening it again for now"; fi
      exit 0
    fi
    echo "$now" >> "$BASE/relaunch.times"
    tail -n 50 "$BASE/relaunch.times" > "$BASE/relaunch.times.tmp" 2>/dev/null && mv -f "$BASE/relaunch.times.tmp" "$BASE/relaunch.times"
    rm -f "$BASE/relaunch.absent"
    unit="$(start_app)"; rc=$?
    up=0
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      if app_running; then up=1; break; fi
      sleep 2
    done
    if [ "$up" = 1 ]; then
      date '+%Y-%m-%d %H:%M' >> "$BASE/relaunch.ok"; tail -n 50 "$BASE/relaunch.ok" > "$BASE/relaunch.ok.tmp" 2>/dev/null && mv -f "$BASE/relaunch.ok.tmp" "$BASE/relaunch.ok"
      say "the app was closed for $((now - since)) seconds or more while an unattended run is open: reopened it ($unit). The watchdog task restarts the session at its next check."
      if command -v notify-send >/dev/null 2>&1; then
        notify-send -a "Claude unattended run" "The Claude app was reopened" "It closed while an unattended run is open. Close it again within $((QUIET / 60)) minutes and it stays closed." >/dev/null 2>&1 || true
      fi
    else
      say "tried to reopen the app ($unit, systemd-run status $rc), but it is not running after 20 seconds. See $BASE/relaunch.err"
    fi
    exit 0 ;;

  status)
    if ! have_systemd; then echo "possible here: no (systemd user services are not available)"
    elif find_app; then echo "possible here: yes (the app's main process is $pid, $exe)"
    elif [ -s "$BASE/app" ]; then echo "possible here: yes (recorded earlier; not found from this shell)"
    else echo "possible here: no ($WHY)"; fi
    if [ -s "$BASE/app" ]; then
      echo "recorded $(fact recorded): program $(fact exe); started as a $(fact method) ($(fact unit))"
      echo "start command: $(tr '\n' ' ' < "$BASE/app.argv" 2>/dev/null)"
    else echo "recorded: nothing yet (relaunch.sh on records it)"; fi
    me="${UNIT_PREFIX:-}"
    if [ -n "$me" ] && grep -q -x 'relaunch=on' "$REG/$me" 2>/dev/null; then echo "this run: on"; else echo "this run: off"; fi
    if checker_active; then echo "checker: running ($UNIT.timer, every $EVERY seconds)"; else echo "checker: not running"; fi
    seen_working
    [ -e "$BASE/relaunch.quiet" ] && echo "note: the app was closed again right after a reopening, so it is left closed until someone starts it by hand"
    if [ -s "$LOG" ]; then echo "last log lines ($LOG):"; tail -n 5 "$LOG" | sed 's/^/  /'; fi
    exit 0 ;;

  off)
    me="${UNIT_PREFIX:-}"; [ -n "$me" ] || { echo "relaunch.sh: call it through the run folder's relaunch.sh" >&2; exit 2; }
    [ -f "$REG/$me" ] && sed -i '/^relaunch=on$/d' "$REG/$me"
    if [ -z "$(wanting)" ] && checker_active; then
      systemctl --user stop "$UNIT.timer" 2>/dev/null
      rm -f "$BASE/relaunch.absent" "$BASE/relaunch.quiet"
      echo "off for this run; no other open run wants it, so the checker was stopped"
    else echo "off for this run"; fi
    exit 0 ;;

  try)
    [ -s "$BASE/app" ] || { echo "relaunch.sh: nothing is recorded yet: run 'relaunch.sh on' first" >&2; exit 2; }
    unit="$(start_app)"; rc=$?
    if [ "$rc" = 0 ]; then echo "ran the recorded start command ($unit): $(tr '\n' ' ' < "$BASE/app.argv")"
      echo "With the app already running, its window should have come to the front and nothing else should have changed."
    else echo "the recorded start command failed (systemd-run status $rc); see $BASE/relaunch.err:"; tail -n 3 "$BASE/relaunch.err" 2>/dev/null; fi
    exit "$rc" ;;

  on) ;;
  *) usage; exit 2 ;;
esac

# ---------------------------------------------------------------- on
me="${UNIT_PREFIX:-}"; RUN="${RUN_DIR:-}"
[ -n "$me" ] && [ -n "$RUN" ] || { echo "relaunch.sh: call it through the run folder's relaunch.sh" >&2; exit 2; }
have_systemd || { echo "relaunch.sh: systemd user services are not available here, so the app cannot be reopened by a timer" >&2; exit 3; }
find_app || { echo "relaunch.sh: $WHY" >&2; exit 3; }
mkdir -p "$REG" 2>/dev/null || { echo "relaunch.sh: cannot write to $BASE" >&2; exit 3; }
# The command line, one argument per line (files in /proc report size 0, so test the copy, not the source).
# An argument with a line break cannot be kept this way: the program alone then. The first argument becomes the
# program's full path unless it already is one, so that the start does not depend on a PATH or a directory.
tr '\0' '\n' < "/proc/$pid/cmdline" > "$BASE/app.argv.tmp" 2>/dev/null
nargs="$(tr -cd '\0' < "/proc/$pid/cmdline" 2>/dev/null | wc -c)"
if [ ! -s "$BASE/app.argv.tmp" ] || [ "$nargs" != "$(wc -l < "$BASE/app.argv.tmp")" ]; then
  printf '%s\n' "$exe" > "$BASE/app.argv.tmp"
else
  first="$(head -n 1 "$BASE/app.argv.tmp")"
  case "$first" in /*) [ -x "$first" ] || first="$exe" ;; *) first="$exe" ;; esac
  { printf '%s\n' "$first"; tail -n +2 "$BASE/app.argv.tmp"; } > "$BASE/app.argv.tmp2" && mv -f "$BASE/app.argv.tmp2" "$BASE/app.argv.tmp"
fi
mv -f "$BASE/app.argv.tmp" "$BASE/app.argv"
# How the desktop started it: as a user service whose main process it is, or (anything else) in a scope.
unit="$(systemctl --user show '*.service' -p Id -p MainPID 2>/dev/null | awk -F= -v pid="$pid" '
  $1 == "Id" { id = $2 } $1 == "MainPID" { mp = $2 } /^$/ { if (mp == pid && id != "") print id; id = ""; mp = "" }
  END { if (mp == pid && id != "") print id }' | head -n 1)"
if [ -n "$unit" ]; then
  method="service"
  slice="$(systemctl --user show "$unit" -p Slice --value 2>/dev/null)"
  wd="$(systemctl --user show "$unit" -p WorkingDirectory --value 2>/dev/null)"; wd="${wd#!}"
  et="$(systemctl --user show "$unit" -p ExitType --value 2>/dev/null)"
  case "$unit" in *@*) unitbase="${unit%%@*}" ;; *) unitbase="$(printf '%s' "${unit%.service}" | sed -E 's/-relaunch[0-9]+$//')" ;; esac
else
  method="scope"; et=""
  unit="$(sed -n 's/^0:://p' "/proc/$pid/cgroup" 2>/dev/null | awk -F/ '{ print $NF }')"
  wd="$(readlink "/proc/$pid/cwd" 2>/dev/null)"
  case "$unit" in
    app-*.scope) unitbase="$(printf '%s' "${unit%.scope}" | sed -E 's/-(relaunch)?[0-9]+$//')"       # also a unit this tool made earlier
                 slice="$(systemctl --user show "$unit" -p Slice --value 2>/dev/null)" ;;
    *) unitbase="app-claude-unattended"; slice="app.slice" ;;
  esac
fi
{ printf 'exe=%s\nmethod=%s\nunit=%s\nunitbase=%s\nslice=%s\nworkdir=%s\nexittype=%s\nrecorded=%s\n' \
    "$exe" "$method" "$unit" "$unitbase" "$slice" "$wd" "$et" "$(date '+%Y-%m-%d %H:%M')"; } > "$BASE/app.tmp" && mv -f "$BASE/app.tmp" "$BASE/app"
# The timer runs the copy in the state folder, so that it does not depend on any run folder or on the skill.
if [ ! -e "$BASE/relaunch.sh" ] || ! cmp -s "$0" "$BASE/relaunch.sh"; then
  cp -f "$0" "$BASE/relaunch.sh.tmp" && chmod 755 "$BASE/relaunch.sh.tmp" && mv -f "$BASE/relaunch.sh.tmp" "$BASE/relaunch.sh" || { echo "relaunch.sh: cannot write $BASE/relaunch.sh" >&2; exit 3; }
fi
[ -f "$REG/$me" ] || printf 'dir=%s\nstarted=%s\n' "$RUN" "$(date '+%Y-%m-%d %H:%M')" > "$REG/$me"
grep -q -x 'relaunch=on' "$REG/$me" || echo "relaunch=on" >> "$REG/$me"
rm -f "$BASE/relaunch.absent" "$BASE/relaunch.quiet" "$BASE/relaunch.limit"
if ! checker_active; then
  systemctl --user reset-failed "$UNIT.service" "$UNIT.timer" 2>/dev/null
  systemd-run --user --quiet --collect --unit="$UNIT" --on-active="$EVERY" --on-unit-active="$EVERY" \
    --timer-property=AccuracySec=1s --description="Reopens the Claude app when it closes while an unattended run is open" \
    --setenv=RELAUNCH_UNIT="$UNIT" --setenv=RELAUNCH_EVERY="$EVERY" --setenv=RELAUNCH_QUIET="$QUIET" --setenv=RELAUNCH_MAX_PER_HOUR="$MAXH" \
    -p MemoryMax=256M -p Nice=10 -- "$BASE/relaunch.sh" tick ||
    { echo "relaunch.sh: could not start the checker's timer" >&2; sed -i '/^relaunch=on$/d' "$REG/$me"; exit 3; }
fi
echo "on for this run. Recorded: program $exe, started as a $method ($unit)."
echo "  start command: $(tr '\n' ' ' < "$BASE/app.argv")"
echo "  checker: $UNIT.timer, every $EVERY seconds, while a run that asked for it is open. Log: $RUN/relaunch.log"
echo "  If the app closes, it is reopened $EVERY to $((EVERY * 2)) seconds later. If it is closed again within $((QUIET / 60)) minutes of that, it stays closed."
echo "  Tell the user this before the line. 'relaunch.sh try' runs the start command once now; 'relaunch.sh off' turns it off."
echo "  It $(seen_working)."
exit 0
