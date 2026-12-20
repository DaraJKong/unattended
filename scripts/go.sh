#!/usr/bin/env bash
# Record "the commitment" in a run's state file: the user is told they can go, and from then on the session
# asks them nothing and waits for nothing from them. It first checks the setup the commitment relies on, so
# that the line is not written too early.
#
# The line has to be the last line of the LAST message of a turn. The app folds away whatever is written
# between tool calls, and on three runs the user never saw a line that was written there. So the order is:
#   1. go.sh --wake     as a background Bash call of its own (run_in_background): it waits until a turn has ended
#                       with the line, then exits, and that exit starts the next turn, where the work begins
#   2. go.sh            the last tool call of the turn
#   3. end the turn with one message: the note for the user and, as its last line, the line
# The skill's hooks hold this: after go.sh other tool calls are refused, and a turn that ends without the line is
# sent back to write it. Without hooks, go.sh --wake reads the session's record and says what it found.
#
# Usage:  go.sh                    check, record the commitment, print the line to write to the user
#         go.sh --wake [seconds]   wait (900 s at most by default) until the line was shown; exit 0 when it was,
#                                  1 when a turn ended without it, the hooks could not confirm it, or time ran out
#         go.sh --check            check only; record nothing
#         go.sh --force "<why>"    record it although a check fails (the reason goes into the log)
#         go.sh --reopen           the user has taken back the lead (they wrote, and asked or changed something):
#                                  the commitment is suspended and questions are allowed, until go.sh runs again
#   RUN_DIR  the run folder (the run folder's own go.sh sets it; default: the folder above this script)
#   DISK_MIN megabytes that must be free (default 2048, as in detached.sh)
# What it checks: the state file has no "<TODO" left (the brief, the questions and answers, limits and
# permissions, the definition of done, the next step, the auto-resume ids, the skill-notes line, who started the run); a detached job,
# a watcher and a capped command have each run once from this run folder (so their permission prompts, if any,
# were answered while the user was there); the watchdog prompt has no blanks; what the Auto-resume line says
# about the app relauncher ("app relaunch on") matches whether it is on for this run; and the disk has room.
# It also wants the wake of step 1 to be running. What it leaves in the run folder: .line-owed until a turn has
# ended with the line, then .line-shown (or .line-unconfirmed when the hooks gave up after three tries).
# What it prints: notes on stderr, and on stdout only the line for the user (when the commitment is recorded).
# Exit: 0 recorded (or check passed); 1 a check failed, nothing recorded; 2 usage error or no state file
set -uo pipefail
LINE_TEXT='YOU CAN GO NOW. I HAVE EVERYTHING I NEED AND WILL NOT STOP TO ASK OR WAIT FOR YOU.'
LINE="**$LINE_TEXT**"
RUN="${RUN_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
F="$RUN/STATE.md"
mode="go"; why=""
case "${1:-}" in
  "") ;;
  --check) mode="check" ;;
  --reopen) mode="reopen" ;;
  --wake) mode="wake" ;;
  --force) mode="force"; why="${2:-}"
           [ -n "$why" ] || { echo 'go.sh: --force needs the reason in quotes' >&2; exit 2; } ;;
  *) awk 'NR > 1 && /^set -uo pipefail/ { exit } NR > 1' "$0" >&2; exit 2 ;;
esac
BASE="${XDG_STATE_HOME:-$HOME/.local/state}/claude-unattended"
if [ "$mode" = "wake" ]; then
  max="${2:-${WAKE_MAX:-900}}"; case "$max" in ""|*[!0-9]*) max=900 ;; esac
  echo "$$" > "$RUN/.wake" 2>/dev/null
  trap 'rm -f "$RUN/.wake" 2>/dev/null' EXIT
  t0="$(date +%s)"; tp=""; bad=0
  newer() { [ -e "$1" ] && [ "$(stat -c %Y "$1" 2>/dev/null || echo 0)" -ge "$t0" ]; }
  last_turn() {   # what the session's record says about its last message: "line", "noline" or nothing
    if [ -z "$tp" ]; then
      # A run can be registered for several session ids (a resumed or forked session): the record written last counts.
      local sid files=()
      while IFS= read -r sid; do
        case "$sid" in ""|*[!A-Za-z0-9_.-]*) continue ;; esac
        for f in "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"/projects/*/"$sid".jsonl; do [ -f "$f" ] && files+=("$f"); done
      done < <(sed -n 's/^session=//p' "$BASE/runs/${UNIT_PREFIX:-none}" 2>/dev/null)
      [ "${#files[@]}" -gt 0 ] || return 0
      tp="$(ls -t "${files[@]}" 2>/dev/null | head -n 1)"
      [ -n "$tp" ] || return 0
    fi
    local e; e="$(tail -c 400000 "$tp" 2>/dev/null | grep '"type":"assistant"' | grep -v '"isSidechain":true' | tail -n 1)"
    case "$e" in *'"stop_reason":"end_turn"'*) case "$e" in *"$LINE_TEXT"*) echo line ;; *) echo noline ;; esac ;; esac
  }
  while :; do
    now="$(date +%s)"
    if newer "$RUN/.line-shown"; then
      sleep 2
      echo "The line reached the user as the last message of a turn. Start the work now, at \"Next step\" in $F."
      exit 0
    fi
    if newer "$RUN/.line-unconfirmed"; then
      echo "The hooks could not confirm that a turn ended with the line (three tries). If the last message of your previous turn did not end with it, end this turn's last message with it, once: $LINE"
      echo "Then carry on with the work at \"Next step\" in $F."
      exit 1
    fi
    if [ -e "$RUN/.line-owed" ]; then
      case "$(last_turn)" in
        line)     # no hook marked it (the hooks are not active here): the session's record shows it
          { date '+%s %Y-%m-%d %H:%M'; echo "seen in the session's record by go.sh --wake"; } > "$RUN/.line-shown" 2>/dev/null
          rm -f "$RUN/.line-owed" "$RUN/.line-refused" "$BASE/owed.${UNIT_PREFIX:-none}" 2>/dev/null
          continue ;;
        noline)   # a turn has ended without it; give the stop hook time to send the session back first
          [ "$bad" = 0 ] && bad="$now"
          if [ $((now - bad)) -ge "${WAKE_GRACE:-45}" ]; then
            echo "Your last turn ended WITHOUT the line as its last message, so the user has not seen it (text written between tool calls is folded away in the app)."
            echo "Do this now: start go.sh --wake again as a background Bash call, then end this turn with one message whose last line is exactly:"
            echo "$LINE"
            exit 1
          fi ;;
        *) bad=0 ;;
      esac
    fi
    if [ $((now - t0)) -ge "$max" ]; then
      if [ -e "$RUN/.line-owed" ]; then
        echo "No turn has ended with the line in $max seconds. End your turn now with one message whose last line is exactly:"
        echo "$LINE"
      else
        echo "go.sh --wake: go.sh did not record the commitment in $max seconds. Arm the wake again when you are ready for it."
      fi
      exit 1
    fi
    sleep 2
  done
fi
if [ ! -s "$F" ]; then
  echo "go.sh: $F is missing or empty" >&2
  [ -s "$F.bak" ] && echo "  $F.bak holds the last good copy: restore it first (cp '$F.bak' '$F')" >&2
  exit 2
fi
now="$(date '+%Y-%m-%d %H:%M')"
setline() {   # <keyword> <new line>: replace the first line that starts with "<keyword>:", or add it after line 1
  awk -v key="$1:" -v new="$2" '
    !done && index($0, key) == 1 { print new; done = 1; next }
    { print }
    END { if (!done) exit 3 }' "$F" > "$F.tmp"
  case $? in
    0) mv -f "$F.tmp" "$F" ;;
    3) { sed -n 1p "$F"; printf '\n%s\n' "$2"; sed 1d "$F"; } > "$F.tmp" && mv -f "$F.tmp" "$F" ;;
    *) rm -f "$F.tmp"; echo "go.sh: could not rewrite $F" >&2; return 1 ;;
  esac
}
logline() {
  [ -n "$(tail -c 1 "$F")" ] && echo >> "$F"
  printf -- '- %s %s\n' "$now" "$1" >> "$F"
}

if [ "$mode" = "reopen" ]; then
  setline COMMITMENT "COMMITMENT: reopened $now by the user's own message. Questions are allowed again; once nothing is open: go.sh --wake, go.sh, and the line at the end of that turn." || exit 1
  rm -f "$RUN/.line-owed" "$RUN/.line-refused" "$RUN/.line-shown" "$RUN/.line-unconfirmed" "$BASE/owed.${UNIT_PREFIX:-none}" 2>/dev/null
  logline "COMMITMENT reopened: the user took back the lead."
  echo "commitment suspended in $F: you may ask the user. When nothing is open any more: go.sh --wake in the background, go.sh, and end that turn with the line as the last line of its last message."
  exit 0
fi

problems=()
status="$(sed -n 's/^STATUS:[[:space:]]*\([A-Za-z]*\).*/\1/p' "$F" | head -n 1)"
case "$status" in DONE|STOPPED) problems+=("STATUS is $status: this run has ended; set STATUS back to WORKING first if it is being taken up again") ;; esac
if grep -q '<TODO' "$F"; then
  problems+=("the state file still has unfilled parts: $(grep -n '<TODO' "$F" | cut -c1-70 | head -n 6 | tr '\n' ';')")
fi
grep -q '^COMMITMENT:' "$F" || problems+=("the state file has no COMMITMENT line (it was in the template, under STATUS)")
ranjob=0
for d in "$RUN"/jobs/*.done; do
  [ -e "$d" ] || continue
  line="$(cat "$d" 2>/dev/null)"
  [[ "$line" == "result=success code=exited status=0 "* ]] && { ranjob=1; break; }
done
[ "$ranjob" = 1 ] || problems+=("no detached job has finished with success from this run folder yet: run one (job.sh selftest 200M -- true)")
[ -e "$RUN/.used-watch" ] || problems+=("watch.sh has not been used yet: arm it once for that test job (as a background Bash call)")
[ -e "$RUN/.used-run" ] || problems+=("run.sh has not been used yet: run one command through it (run.sh true)")
if [ -f "$RUN/watchdog_prompt.txt" ] && grep -q -E '<MAIN_SESSION_ID>|<LIMIT_WINDOWS>' "$RUN/watchdog_prompt.txt" &&
   ! grep -q -i -E '^Auto-resume:.*watchdog task "?none' "$F"; then
  problems+=("watchdog_prompt.txt still has blanks (<MAIN_SESSION_ID> or <LIMIT_WINDOWS>): was the watchdog task created from a filled prompt? If there is no watchdog here, write 'watchdog task none: <why>' on the Auto-resume line")
fi
# The app relauncher: what the state file says and what is set up have to agree.
relon=0; grep -q -x 'relaunch=on' "${XDG_STATE_HOME:-$HOME/.local/state}/claude-unattended/runs/${UNIT_PREFIX:-none}" 2>/dev/null && relon=1
if grep -q -i -E '^Auto-resume:.*app relaunch "?on' "$F"; then
  if [ "$relon" != 1 ] || ! systemctl --user is-active --quiet "${RELAUNCH_UNIT:-claude-unattended-relaunch}.timer" 2>/dev/null; then
    problems+=("the Auto-resume line says 'app relaunch on', but its checker is not running for this run: run relaunch.sh on, or write 'app relaunch off: <why>'")
  fi
elif [ "$relon" = 1 ]; then
  problems+=("the app relauncher is on for this run, but the Auto-resume line does not say 'app relaunch on': write it there, or turn it off with relaunch.sh off")
fi
wpid="$(cat "$RUN/.wake" 2>/dev/null)"
if [ "$mode" != "check" ]; then
  case "$wpid" in ""|*[!0-9]*) wpid="" ;; esac
  if [ -z "$wpid" ] || ! kill -0 "$wpid" 2>/dev/null; then
    problems+=("no wake is armed: run 'go.sh --wake' first, as a Bash call of its own with run_in_background (never with &). This turn has to end with the line, and the wake starts the next turn, where the work begins")
  fi
fi
min="${DISK_MIN:-2048}"
free="$(df -Pm "$RUN" 2>/dev/null | awk 'NR == 2 { print $4 }')"
if [ -n "$free" ] && [ "$free" -lt "$min" ]; then problems+=("only $free MB of disk are free here (under $min MB): detached jobs will not start"); fi

if [ ${#problems[@]} -gt 0 ]; then
  echo "go.sh: not ready for the commitment:" >&2
  for p in "${problems[@]}"; do echo "  - $p" >&2; done
  if [ "$mode" != "force" ]; then
    [ "$mode" = "check" ] || echo "Fix these, or record it anyway with: go.sh --force \"<why this is fine>\"" >&2
    exit 1
  fi
fi
reg="${XDG_STATE_HOME:-$HOME/.local/state}/claude-unattended/runs"
if ! grep -l -x -F "dir=$RUN" "$reg"/* 2>/dev/null | xargs -r grep -q '^session=' 2>/dev/null; then
  echo "go.sh: note: no session is registered for this run's hooks (run resume.sh <session id>). Without them nothing reminds the session of the commitment; the rules hold all the same." >&2
fi
if [ "$mode" = "check" ]; then
  echo "go.sh: the mechanical checks pass. Before the line, also make sure that: no question for the user is open (think the work through to its end, delivery included); what the work will need approval for is settled; every other kind of command or tool the work needs has run once; both auto-resume layers are armed and the watchdog's test run did not stop to ask."
  echo "Then, in this order: go.sh --wake as a background Bash call; go.sh as the last tool call of the turn; and end the turn with one message, the note for the user and the line as its last line."
  exit 0
fi

setline COMMITMENT "COMMITMENT: made $now. The user was told they can go: ask them nothing and wait for nothing from them. Decide, record it under \"Decisions made without the user\", continue." || exit 1
# The setup's own STATUS text is out of date from here on: replace the whole line, not only its first word.
if [ "$status" = "SETUP" ]; then
  setline STATUS "STATUS: WORKING: the commitment is made and the user may be gone; the work starts at \"Next step\". (Rewrite this line as the work moves on.)" || exit 1
fi
if [ "$mode" = "force" ]; then logline "COMMITMENT made (forced: $why): the user was told they can go."
else logline "COMMITMENT made: the user was told they can go."; fi
cp -f "$F" "$F.bak.tmp" 2>/dev/null && mv -f "$F.bak.tmp" "$F.bak"
# The line is owed until a turn has ended with it: the hooks and go.sh --wake go by these marks.
rm -f "$RUN/.line-shown" "$RUN/.line-unconfirmed" "$RUN/.line-refused" 2>/dev/null
date '+%s %Y-%m-%d %H:%M' > "$RUN/.line-owed" 2>/dev/null
mkdir -p "$BASE" 2>/dev/null && : > "$BASE/owed.${UNIT_PREFIX:-none}" 2>/dev/null
{ echo "commitment recorded in $F."
  echo "THE USER HAS NOT SEEN THE LINE YET. This was the last tool call of the turn: call no other tool now (the hooks refuse it)."
  echo "End the turn with ONE message: your note for the user (what you assumed, what has to stay as it is, where progress shows, how to stop the run) and, as its LAST LINE, the line below, unchanged."
  echo "Text written before or between tool calls is folded away in the app and does not count. Do not start the work in this turn: the wake starts your next turn seconds after this one ends."
  echo; } >&2
echo "$LINE"
