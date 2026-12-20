#!/usr/bin/env bash
# The hooks of the unattended skill. They make "the commitment" hold mechanically: once a run's state file says
# the user was told they can go, this session is kept from waiting for them.
#
# init.sh installs this file as <state>/claude-unattended/hook.sh (state = $XDG_STATE_HOME or ~/.local/state),
# and the skill's frontmatter calls it from there. It reads the hook's JSON on stdin.
#   hook.sh stop         Stop hook. While the line for the user is owed (go.sh has recorded the commitment and
#                        no turn has ended with the line yet): a turn whose last message holds the line may end,
#                        and the line counts as shown; a turn that ends without it is sent back to write it
#                        (exit 2), at most three times. The app folds away text written between tool calls, so
#                        only the last message of a turn is sure to be seen. A turn whose last message holds the
#                        line may also end when go.sh --wake has marked it as shown before this hook ran.
#                        Otherwise: when the commitment is made, the run is not DONE, STOPPED or WAITING, and
#                        nothing of the run is running in the background, it stops the turn from ending, once per
#                        turn, with a reminder of what to do instead (exit 2, message on stderr).
#   hook.sh tool         PreToolUse hook for every tool: while the line is owed, a tool call of the main session
#                        is refused (exit 2), so that the turn ends with the line at once instead of after more
#                        work. At most three refusals, and only in the ten minutes after go.sh.
#   hook.sh ask          PreToolUse hook for the tools that ask the user (AskUserQuestion, EnterPlanMode): once
#                        the commitment is made they are refused (exit 2, message on stderr).
#   hook.sh permission   PermissionRequest hook: once the commitment is made, a permission prompt that nobody
#                        would answer is declined (never approved), so that the session moves on.
# It acts only on runs registered for the session that calls it (init.sh --session), and it fails open: with
# any doubt (no registry, no session id, an unreadable state file) it exits 0 and changes nothing.
# Claude Code drops a skill's hooks when the session is restarted or resumed, until the skill is invoked again;
# each call here leaves a mark (.hook-seen in the run folder) by which resume.sh notices that.
mode="${1:-}"
base="${XDG_STATE_HOME:-$HOME/.local/state}/claude-unattended"
reg="$base/runs"
[ -d "$reg" ] || exit 0
LINE_TEXT='YOU CAN GO NOW. I HAVE EVERYTHING I NEED AND WILL NOT STOP TO ASK OR WAIT FOR YOU.'
# The hook for every tool call has to cost next to nothing: without a line owed anywhere it ends here.
if [ "$mode" = "tool" ]; then compgen -G "$base/owed.*" >/dev/null 2>&1 || exit 0; fi
input="$(head -c 400000 2>/dev/null | tr '\n\r' '  ')"
sid="$(printf '%s' "$input" | grep -o '"session_id"[[:space:]]*:[[:space:]]*"[^"]*"' | head -n 1 |
       sed 's/^"session_id"[[:space:]]*:[[:space:]]*"\(.*\)"$/\1/')"
case "$sid" in ""|*[!A-Za-z0-9_.-]*) exit 0 ;; esac

# The first run of this session whose commitment is made and which has not ended.
dir=""; prefix=""; status=""
for f in "$reg"/*; do
  [ -f "$f" ] || continue
  grep -q -x "session=$sid" "$f" 2>/dev/null || continue
  d="$(sed -n 's/^dir=//p' "$f" | head -n 1)"
  [ -n "$d" ] && [ -r "$d/STATE.md" ] || continue
  : > "$d/.hook-seen" 2>/dev/null      # lets resume.sh tell whether the hooks are still active in this session
  grep -q '^COMMITMENT: made' "$d/STATE.md" 2>/dev/null || continue
  s="$(sed -n 's/^STATUS:[[:space:]]*\([A-Za-z]*\).*/\1/p' "$d/STATE.md" | head -n 1)"
  case "$s" in DONE|STOPPED) continue ;; esac
  # A run that still owes the user the line comes before the session's other runs.
  if [ -e "$d/.line-owed" ]; then dir="$d"; prefix="$(basename "$f")"; status="$s"; break; fi
  [ -n "$dir" ] || { dir="$d"; prefix="$(basename "$f")"; status="$s"; }
done
[ -n "$dir" ] || exit 0

line_done() {   # <new marker>: the line is no longer owed
  { date '+%s %Y-%m-%d %H:%M'; cat "$dir/.line-owed" 2>/dev/null; } > "$dir/$1" 2>/dev/null
  rm -f "$dir/.line-owed" "$dir/.line-refused" "$base/owed.$prefix" 2>/dev/null
}
case "$mode" in
  tool)
    [ -e "$dir/.line-owed" ] || exit 0
    # A helper's calls are not the main session's turn: leave them alone.
    printf '%s' "$input" | grep -q '"agent_id"[[:space:]]*:[[:space:]]*"[^"]' && exit 0
    now="$(date +%s)"; t0="$(sed -n '1s/[^0-9].*//p' "$dir/.line-owed" 2>/dev/null)"
    case "$t0" in ""|*[!0-9]*) exit 0 ;; esac
    [ $((now - t0)) -gt 600 ] && exit 0
    n="$(wc -l 2>/dev/null < "$dir/.line-refused" || echo 0)"
    [ "${n:-0}" -ge 3 ] && exit 0
    echo "$now" >> "$dir/.line-refused" 2>/dev/null
    cat >&2 <<EOF
Unattended run in $dir: go.sh has recorded the commitment, and the user has not seen the line yet, so this tool call was refused. Text written between tool calls is folded away in the app; only the last message of a turn is sure to be seen. End this turn now, with no further tool call: one message with your note for the user and, as its last line, exactly:
**$LINE_TEXT**
The wake you armed (go.sh --wake) starts your next turn seconds later, and the work begins there. If you are a helper and not the main session, this is not for you: repeat your call.
EOF
    exit 2 ;;
  stop)
    if [ -e "$dir/.line-owed" ]; then
      shown=0
      if printf '%s' "$input" | grep -q '"last_assistant_message"'; then
        printf '%s' "$input" | grep -q -F "$LINE_TEXT" && shown=1
      else   # an older Claude Code: look at the last message in the session's record (it can lag behind)
        tp="$(printf '%s' "$input" | grep -o '"transcript_path"[[:space:]]*:[[:space:]]*"[^"]*"' | head -n 1 |
              sed 's/^"transcript_path"[[:space:]]*:[[:space:]]*"\(.*\)"$/\1/')"
        if [ -n "$tp" ] && [ -r "$tp" ]; then
          last="$(tail -c 400000 "$tp" 2>/dev/null | grep '"type":"assistant"' | grep -v '"isSidechain":true' | tail -n 1)"
          case "$last" in *'"stop_reason":"end_turn"'*) case "$last" in *"$LINE_TEXT"*) shown=1 ;; esac ;; esac
        fi
      fi
      if [ "$shown" = 1 ]; then line_done .line-shown; exit 0; fi
      tries="$(grep -c '^asked ' "$dir/.line-owed" 2>/dev/null)"
      if [ "${tries:-0}" -ge 3 ]; then line_done .line-unconfirmed; exit 0; fi
      echo "asked $(date +%s)" >> "$dir/.line-owed" 2>/dev/null
      cat >&2 <<EOF
Unattended run in $dir: the commitment is recorded, but the user has not seen the line: this turn's last message does not hold it. Text written between tool calls is folded away in the app, so a line written earlier in the turn does not count. Reply now with one message and no tool call: your note for the user (what you assumed, what has to stay as it is, where progress shows, how to stop the run) and, as its last line, exactly:
**$LINE_TEXT**
Then the turn may end. If no wake is armed (go.sh --wake as a background Bash call), the next scheduled check starts the work.
EOF
      exit 2
    fi
    # go.sh --wake can see the line first, mark it and end before this hook runs: a turn that ends with the line
    # may end all the same. Sent back to work, it would fold the line away.
    printf '%s' "$input" | grep -q -F "$LINE_TEXT" && exit 0
    printf '%s' "$input" | grep -q '"stop_hook_active"[[:space:]]*:[[:space:]]*true' && exit 0
    [ "$status" = "WAITING" ] && exit 0
    # Something of this run still works in the background: ending the turn to wait for it is right.
    if systemctl --user list-units --no-legend --plain --state=active,activating,deactivating "$prefix-*.service" 2>/dev/null | grep -q .; then exit 0; fi
    if printf '%s' "$input" | grep -q '"background_tasks"[[:space:]]*:[[:space:]]*\[[[:space:]]*[^][:space:]]'; then exit 0; fi
    # Never more than three reminders in fifteen minutes, whatever else happens.
    now="$(date +%s)"; pushes="$dir/.stop-reminders"; recent=0
    if [ -f "$pushes" ]; then recent="$(awk -v now="$now" '$1 + 900 > now { n++ } END { print n + 0 }' "$pushes" 2>/dev/null)"; fi
    [ "${recent:-0}" -ge 3 ] && exit 0
    echo "$now" >> "$pushes" 2>/dev/null
    cat >&2 <<EOF
Unattended run in $dir: the user was told they can go, the work is not marked done, and nothing of this run is running in the background. Do not end the turn to wait for the user, and do not end it with a question for them.
- Work remains: carry on from "Next step" in $dir/STATE.md.
- The work is finished: verify the definition of done, set STATUS: DONE in STATE.md, remove the cron job, disable the watchdog task, and report.
- You can only wait for something that clears by itself (a usage limit, a service that is down, disk space another program holds): set STATUS to "WAITING: <for what>", say so in one line and end the turn; the cron job looks again.
- The user has just written and taken back the lead (asked something, changed the brief, told you to stop or to wait): run $dir/go.sh --reopen, or set STATUS: STOPPED if they ended the run.
This reminder comes once per turn.
EOF
    exit 2 ;;
  ask)
    cat >&2 <<EOF
Unattended run in $dir: the user was told they can go, so this session does not ask them or wait for them. Decide it yourself from the brief and what you know of their aims, prefer the choice that is easier to undo, write it under "Decisions made without the user" in $dir/STATE.md with the other option and how to switch, and continue. A step that needs their approval and was not authorized before they left stays undone: prepare it and list it under "Left for the user".
If the user has just written and taken back the lead themself, run $dir/go.sh --reopen first; then you may ask.
EOF
    exit 2 ;;
  permission)
    msg="Unattended run in $dir: the user was told they can go, and nobody is here to answer a permission prompt, so this call was declined instead of left waiting. It was not approved: do not try to reach the same effect another way. Carry on with work that needs no new approval, and leave this step prepared for the user under 'Left for the user' in STATE.md. If the user is in fact here and wants to approve it, they can say so; run go.sh --reopen then."
    msg="${msg//\\/\\\\}"; msg="${msg//\"/\\\"}"
    printf '{"hookSpecificOutput": {"hookEventName": "PermissionRequest", "decision": {"behavior": "deny", "message": "%s", "interrupt": false}}}\n' "$msg"
    exit 0 ;;
  *) exit 0 ;;
esac
