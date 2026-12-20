# Setup, auto-resume and resuming

The details behind session rules 3, 4 and 9 in SKILL.md. The job tools and the machine are in `jobs-and-machine.md`; usage limits, your own context and helpers are in `limits-context-helpers.md`.

## Contents
- What interrupts a run, and what catches it
- What is not covered
- The start, step by step
- Auto-resume, layer 1: the in-session cron job
- Auto-resume, layer 2: the watchdog task
- Reopening the app when it closes (optional)
- The hooks
- Permission modes and prompts
- Keeping the machine awake
- Resuming, case by case
- Ending a run
- Sessions outside the desktop app
- What earlier long runs taught

## What interrupts a run, and what catches it

| What happens | What it does | What catches it |
|---|---|---|
| A usage limit (5-hour or weekly) | Cuts the turn, with or without notice. Helpers stop too. Detached jobs run on. | Layer 1 keeps firing and gets through after the reset; a one-shot cron job a few minutes after the stated reset is sooner; layer 2 follows within the hour. |
| A server or API error, a network outage | The turn ends with an error. | Layer 1 within about half an hour, then layer 2. |
| A turn that ends early, with work left | The session sits idle. | The stop hook sends the turn back to work once; layer 1 after that. |
| A compaction | The conversation shrinks to a summary. | The state file, the first 5,000 tokens of SKILL.md (which come back by themselves), `resume.sh`. |
| A job fails, hangs or is killed | The job ends, or never does. | The done flag and the watcher wake the session; `MAXTIME` ends a hung job; `STALL_MIN` on the watcher and the log line's age in `jobs.sh` show a stalled one. |
| A command or job runs out of memory | It dies alone, inside its own cap. | `run.sh` returns 137; a job's flag says `result=oom-kill`. The app and the session are untouched. |
| The disk fills up | Writes fail; a state file can be cut short. | `job.sh` will not start under `DISK_MIN` and stops running jobs before the disk is full (`note=disk-low`); `LOG_MAX` stops a job that prints without end; `STATE.md.bak` holds the last good state. |
| The app restarts or crashes | The session, its background tasks (watchers) and maybe the cron job are gone; the skill's hooks are gone. Detached jobs run on. | With the app relauncher on, a timer outside the app opens it again two to four minutes later; without it, the session waits until someone opens the app. Once the app is open, layer 2 nudges the session (a run that fell due while the app was closed runs at the next launch). The nudge has you invoke the skill again, check CronList and arm watchers. |
| A permission prompt, or a question to the user | The session would wait for hours. | Trying each kind of command while the user is there; after the line, the hooks decline the prompt and refuse the question, and the work goes on. Layer 2 sends a notification when it finds the session waiting anyway. |
| The cron job expires (30 days) or is lost | Layer 1 is gone. | Layer 2's nudge has you run CronList and create it again. |

## What is not covered

Say these to the user before the line, in a sentence or two; they are the limits of what "you can go" means.

- **The app closed, the computer off, asleep or offline.** Nothing in the session runs until the app is open again on a machine that is awake and online. Detached jobs survive the app being closed, not a shutdown. Once the app is open, layer 2 brings the session back without the user doing anything more. Opening a closed app is the relauncher's part, where the user allowed it and it can work; without it, a closed app stays closed until they open it.
- **A reboot or a logout.** systemd user units end with the user's last session unless lingering is enabled for the account (`loginctl enable-linger`, a system setting and therefore the user's decision). After a reboot the jobs are gone without done flags; a resume relaunches them from `jobs/<name>.cmd`. The relauncher's checker is gone too, so after a reboot someone has to open the app once.
- **An app that hangs without closing.** Neither layer 2 (which lives in the app) nor the relauncher (which looks for the app's process) notices it.
- **A missing layer.** Without the desktop app's scheduled tasks there is no layer 2: if the session's process ends, the user has to open it again and say "resume".
- **A run that needs the user after all.** If every remaining step needs something only they can give, the run ends with STATUS STOPPED and a report; it does not wait.

## The start, step by step

SKILL.md's "Starting a run" has the order: look, ask, set up, go. What it leaves out:

- **Load the deferred tools in one call.** SKILL.md, step 1, has the ToolSearch list for the desktop app. Names that do not exist in this session simply do not load; that tells you which layer you can build (no scheduled-task tools: no layer 2; no CronCreate: no layer 1).
- **What to look at before asking.** The permission mode and the session id (`get_session` with `"self"`; the id looks like `local_…`), the usage windows with their labels, percentages and reset times and whether extra usage is on (`get_usage`), your context window, the machine (`budget.sh`: cores, RAM, GPU, disk, other runs), and the work's own materials. Read enough of the materials to find the real questions: a question the repository answers is a question wasted.
- **The constraints question** belongs in the first round whenever the request does not already state a budget and a deadline. One way to put it with AskUserQuestion: question "Is there a budget limit or a deadline for this work?", options "No limit and no deadline (Recommended)", "There is a usage or cost limit", "There is a deadline", each with a line on what it means for the run; the user can also type their own answer. If they pick a limit or a deadline, the figure is the follow-up question of the next round.
- **Assumptions instead of questions.** Where the request, the project or the user's standing instructions already answer something, write the answer you assume into the state file, marked "assumed", and name it in the note before the line. The user can still correct it before they go.
- **Several rounds.** A second round after the answers is normal: an answer opens a new question, the setup shows something (a tool that is not installed, a usage window nearly spent, a watchdog that stopped to ask). Ask as soon as you know the question. What is not allowed is a question after the line.
- **Where the line has to stand.** The app shows the last message of a turn in full and folds everything before it (the text between tool calls, the tool calls and their output) into a row the user has to open. In three runs of December 2026 the line went there: twice it was written right after `go.sh` and the turn then went on working for many minutes, and once `go.sh` printed it and it was never written at all. Each time the user sat waiting for a line that the session believed it had given. So the note and the line are one message, the last of its turn, with the line as its last line, and nothing is done after it in that turn.
- **The order.** `go.sh --check` until it passes. Then `go.sh --wake` as a background Bash call: it waits, and exits once a turn has ended with the line, which wakes the session the way a finished job does. Then `go.sh`, the last tool call. Then the message. The next turn begins within seconds, started by the wake, and the work begins there. If the wake is lost (the app restarts in that moment), layer 1 starts the work at its next minute.
- **The note above the line** is short and has no question in it. For example: "I assumed X and Y. Keep the app open and the computer on and online; closing the app pauses me until it is open again, and running jobs continue meanwhile. (With the relauncher on: if the app closes, it opens again by itself two to four minutes later; close it a second time within ten minutes and it stays closed.) Progress is in `<run folder>/STATE.md`. To stop the run, tell me to stop. From the next line on I will not ask you anything, and permission prompts are declined instead of waiting for you."
- **What `go.sh` checks.** It refuses while the state file still has `<TODO` lines, while no detached job, watcher and capped command have run from this run folder, while the watchdog prompt has blanks, while the disk is nearly full, or while no wake is armed. Its checks are mechanical; whether no question is open is yours to judge. `go.sh --check` looks without recording. `go.sh --force "<why>"` records the commitment although a check fails, for a check that truly does not apply (a machine without systemd, a session without scheduled tasks).
- **What `go.sh --wake` reports.** "The line reached the user": start the work. "Your last turn ended without the line" (it reads the session's record when no hook is active): arm the wake again and end the turn with the line. "The hooks could not confirm": they asked three times and did not find the line in the turn's last message; if in doubt, end the turn's last message with it once more. The marks it goes by are in the run folder: `.line-owed` from `go.sh` until a turn has ended with the line, then `.line-shown`; `resume.sh` prints a NOTE while the line is still owed.

## Auto-resume, layer 1: the in-session cron job

- Create it with `CronCreate`: `cron` is `"<M1>,<M2> * * * *"` with the two minutes `init.sh` printed (30 minutes apart, off the busy :00 and :30 marks), `recurring` true, and `prompt` the text of `<run folder>/resume_prompt.txt`, unchanged. The result gives the job's id and its real next run time; write the id on the state file's Auto-resume line.
- It fires only while the session is idle, so it never interrupts work, and it can run late by up to half its period. A check that finds the work on schedule costs one short turn.
- It lives in the session. An app restart may or may not bring it back; CronList tells. A recurring job expires after 30 days, firing one last time with a note: create it again if the run goes on.
- While the session is stopped at a limit, the job keeps firing into it. Expect a pile of identical prompts on return, treat them as one, and look among them for a message from the user.
- For a known wait (a limit's reset time), add a one-shot: `CronCreate` with `recurring` false and the minute, hour, day and month pinned a few minutes after the reset, same prompt.
- A wait of many hours or days is different (a weekly limit that is nearly spent, something outside that takes days). Every scheduled check is a turn of its own that reads the session's whole context again, and a few hundred of them cost real usage: in one run they would have eaten the budget that the pause was meant to save. When you can see such a wait coming and know when it ends: delete the recurring job and create a one-shot just after that time; give the watchdog one run a little later instead of its hourly schedule (`update_scheduled_task` with `fireAt`), so that an app restart in between is still covered; and write into the state file that the session which wakes up arms both recurring layers again.
- At the end of the run, remove it with `CronDelete`.

## Auto-resume, layer 2: the watchdog task

This layer exists in the Claude desktop app. `assets/watchdog_task.md` has the call's fields and the text; `init.sh` writes the filled text to `<run folder>/watchdog_prompt.txt`.

- Create it early in the turn the user's own message started. A task created there can be saved in the session's permission mode; one created later, in a turn that a scheduled prompt started, may get the app's default mode, in which an unattended run stops at its first permission prompt. The result of the call says which mode the task has: tell the user, because only they can change it (Edit on the task's page).
- Pass no `model`: the task then runs on the app's default model, and that is the rule, not a question for the user. The tool wants a model only when the user named one. If the user has set a usage limit or asked to save usage, offer them a small model for this task in the same round as that answer (a watchdog run reads one file and calls three tools); when they say yes, create the task without a model and set it afterwards with `update_scheduled_task`.
- Test it while you are working: `mcp__scheduled-tasks__run_scheduled_task` with the task id, then, after doing something else for a moment, `mcp__scheduled-tasks__list_task_runs` with `limit` 1. Status `succeeded` with "Main session is working." is the result you want. `needs_input` means that the run stands at a permission prompt: ask the user to open that run from the task's page and allow its tools for the task, then test again. Do not write the line while the test shows `needs_input`.
- The prompt's idle test is 35 minutes, a little more than layer 1's cycle: while the cron job is alive the watchdog finds a recent turn and stays quiet. A nudge that arrives while you wait by design for a long job costs one short turn: answer it in a line.
- When the watchdog finds the session at `needs_input` (a prompt the hooks did not cover), it cannot answer for the user. It sends them one notification, if it has the tool, and leaves it there.
- Scheduled tasks run while the app is open and the computer is awake; a run that fell due while the app was closed happens at the next launch. That catch-up run is what restarts the work after a crash.
- At the end of the run, disable the task (`update_scheduled_task` with `enabled` false) and offer the user its deletion in the final report. Deleting a task that has run also archives the sessions of its runs, so it is their call. Check the task's name and its enabled flag before touching one: the list may hold another run's live watchdog.

## Reopening the app when it closes (optional)

Layer 2 lives inside the app: it brings the session back once the app is open, but it cannot open the app. `relaunch.sh` closes that gap on Linux with systemd, if the user says yes. It starts a program on their desktop without them, so it is a permission of the first round, never a default.

- **Asking.** `relaunch.sh status` (from the skill's `scripts/` before the run folder exists) says "possible here: yes" in a session inside the desktop app, on a machine with systemd user services, for an app installed as an ordinary program (not a flatpak, a snap or an AppImage). Then ask, for example: "If the Claude app closes or crashes while I work, may it be reopened automatically?", with "Yes, please reopen it (Recommended)" and "No, leave it closed", and say what a yes means (the points below). Without layer 2 a reopened app would not restart the session: do not ask, and leave it off.
- **Turning it on.** After layer 2 exists: `relaunch.sh on`. It records how the running app was started (its command line and the kind of systemd user unit the desktop made for it), marks this run in the registry, and starts one checker for all runs, a systemd user timer outside the app. Then, while the user is still there, `relaunch.sh try`: it runs the recorded start command once. With the app running, a second start only hands over to the running app, whose window comes to the front. If it prints an error, or a second copy of the app opens, turn it off again (`relaunch.sh off`) and tell the user. Write "app relaunch on" on the state file's Auto-resume line.
- **What the checker does.** Every two minutes it looks for the app's main process. When that is gone at two checks in a row, it starts the app with the recorded command, in a unit like the one the desktop made. So the app is back two to four minutes after it closed. The session itself comes back with the next watchdog run that finds it idle: a run that fell due while the app was closed happens at launch; otherwise expect an hour, and up to two when the closing came shortly before a watchdog run. The checker stops and kills nothing, and it ends by itself when no run that asked for it is open any more.
- **How the user overrules it.** An app that closes again within ten minutes of being reopened is left closed until someone starts it by hand (that is taken as the user's wish, or as a crash at start); from then on the checker watches again. After three reopenings within an hour it holds back. `relaunch.sh off` turns it off for this run, and so does the end of the run. Put this in the note before the line, together with the plain fact that the app will come back if they quit it.
- **What it does not cover.** A reboot or a logout ends the checker with the user's other units: `resume.sh` prints a NOTE when the run asked for it and it is not running, and `relaunch.sh on` starts it again. An app that hangs without exiting is not noticed. A machine that is off or asleep runs no timer.
- **Where to look.** `relaunch.sh status` shows what is recorded, whether the checker runs, its last log lines, and whether it has ever reopened the app on this machine. `<run folder>/relaunch.log` has every reopening with its time; `resume.sh` shows the last lines.
- **How far it is tested.** In December 2026 on Pop!_OS 24.04 (COSMIC, systemd 255): with stand-in programs started both ways a desktop starts apps (a user service, a scope), the reopening after two checks, a leftover helper process that does not count as the app, the stay-closed rule, the hourly limit, and the end of the checker with the run; with the real app (the .deb install), finding and recording it, and `try`, which handed over to the running app and left one app running. A real closing of the app with a run open had not been tried when this was written. `relaunch.sh on` and `status` say whether a reopening has happened on this machine; while it has not, say in the note before the line that this part is untested here.

## The hooks

The skill's frontmatter declares four hooks. Claude Code arms them in a session when the skill is invoked there, and drops them when the session is restarted or resumed, until the skill is invoked again. All four call one script, which `init.sh` installs outside the skill (`~/.local/state/claude-unattended/hook.sh`, or under `$XDG_STATE_HOME`), so they work wherever the skill itself is installed.

They act only when all of this is true: the calling session is registered for a run (`init.sh --session`, or `resume.sh <id>`), that run's state file says `COMMITMENT: made`, and its STATUS is not DONE or STOPPED. In every other case, and whenever anything is unclear, they do nothing.

- **While the line is owed** (from `go.sh` until a turn has ended with it), two things come first. The Stop hook reads the turn's last message (`last_assistant_message` in its input; in a Claude Code without that field, the last message in the session's record): with the line in it the turn ends and the line counts as shown, without it the turn is sent back to write it, three times at most. And a hook on every tool call refuses the call, so that the turn ends at once instead of after more work: at most three refusals, only in the ten minutes after `go.sh`, and never for a helper's calls. When no line is owed, that hook ends before it has read its input.
- **Stop.** When a turn ends, the hook lets it end if its last message holds the line (`go.sh --wake` may have marked the line as shown before the hook ran), if STATUS is WAITING, if a job of the run is active, or if a background task of the session is running (a watcher, a helper). Otherwise it returns the turn once with a reminder of the four cases of rule 9. It never does so twice in a row, and at most three times in fifteen minutes.
- **AskUserQuestion and EnterPlanMode** are refused, with the reminder to decide and record instead.
- **A permission request** is declined with a message. It is never approved: the hook cannot widen what the session may do, it only keeps it from standing still. Treat the decline as the user's no for now, and put the step under "Left for the user".

Checked on Claude Code 2.1.302 in December 2026 with a test skill: all three hooks fired from a skill's frontmatter, the session id they receive is the one in `${CLAUDE_SESSION_ID}` and it stays the same when a session is resumed, and after a resume the hooks were gone until the skill was invoked again. That last point is why the watchdog's nudge has you invoke the skill, and why `resume.sh` prints a NOTE when no hook has run since the previous check. The two hooks for the line were added later in December 2026. In a real run on 18 December (Claude Code 2.1.347, desktop app) the Stop hook ran at the end of the turn with the line and let it end; `go.sh --wake` had read the line in the session's record first and marked it. Replaying that order with made-up input showed that the Stop hook would have sent the turn back to work if the wake had already exited and nothing else was running, so it now lets any turn end whose last message holds the line. The other half of the two hooks, sending back a turn without the line and refusing a tool call while it is owed, has not been seen in a real run yet and is tested with made-up input only. The fields they read are in the hooks reference of Claude Code's documentation.

If a hook gets in the way of something the user wants, they are easy to stand down: `go.sh --reopen` (the user is back in the lead), STATUS DONE or STOPPED (the run has ended), or removing the run's file from `~/.local/state/claude-unattended/runs/`.

## Permission modes and prompts

- An unattended session halts at any permission prompt until someone answers. Three things keep that from happening: a permission mode that does not ask for what the work does (the user's choice), trying one of each kind of command and tool while the user is there (so that "always allow" can be clicked then), and the permission hook after the line.
- Read the mode at the start and tell the user what it means for the run. In a mode that asks before every command or edit, an unattended run gets nothing done once prompts are declined. In plan mode nothing can be changed at all. Switching the mode, adding allow rules and changing settings are the user's to do; never do them yourself, and never click or answer a permission prompt on their behalf.
- In auto mode a classifier decides each action and gives its reason when it blocks one. Take a block as a no: do not retry the same thing in other words. Repeated blocks (three in a row, or twenty in a session) make auto mode fall back to asking, and after the line every such prompt is declined.
- Helpers ask through the same session. A helper that would need a prompt answered gets the same decline; its brief should say that it prepares such steps and reports them.

## Keeping the machine awake

- A machine that is asleep runs nothing: no session, no job, no schedule. Nothing in a run can wake it, so sleep is the one interruption the layers do not bring the work back from until someone wakes the machine.
- `budget.sh` prints what it can read of the desktop's own setting ("sleep when idle: off", "after 30 min", or "not known"; it knows COSMIC and GNOME). If the machine sleeps by itself, or you cannot tell and the run will outlast the user's presence, it is a question for the first round: the reliable answer is that the user turns automatic sleep off for the time of the run. Power settings are theirs; never change them yourself.
- What you can do in addition, as help and not as a guarantee: `mcp__ccd_host__request_keep_awake` with `until: "session_idle"` holds the machine awake through the session's turns and background tasks (an armed watcher counts), lets go about five minutes after the session goes quiet, and in any case after 12 hours, so ask for it again in a resumed turn. `INHIBIT=1` in front of `job.sh` holds a systemd sleep-and-idle inhibitor for as long as that job runs; whether a desktop's own automatic sleep honours it depends on the desktop and the systemd version, and it has not been tested with this skill. A wait with no job running (a usage limit) is covered by neither.
- Neither stops a closed lid or a chosen Sleep. On a laptop, say so before the line.

## Resuming, case by case

`resume.sh` is the first step each time (SKILL.md, "When resuming"). What differs:

- **After a usage limit.** The first turn may hold many copies of the auto-resume prompt and, somewhere among them, a message from the user: look for it first. Helpers that were running stopped with an error and keep their context: continue each with SendMessage. Jobs ran on: their flags tell what happened meanwhile.
- **After a compaction.** The first part of SKILL.md is back in context; the rest of it, the references and the details of the conversation are not. Read the whole state file, then the reference for what you are doing. Treat "Decisions (settled)" as settled. Write no times from memory.
- **After an app restart or crash.** If the relauncher reopened the app, `resume.sh` shows when (the last lines of `relaunch.log`). Background Bash tasks did not survive: every running job needs a new watcher. CronList shows whether layer 1 is still there. The hooks are gone until the skill is invoked again. Helpers' conversations survive: continue them with SendMessage. The context window can be smaller than before the restart; read `get_usage` before planning large reads.
- **After a reboot or a logout.** Jobs that were running are gone and left no done flag (a watcher armed now reports them as vanished). If `resume.sh` notes that the app relauncher's checker is not running, start it again with `relaunch.sh on`. Relaunch what is safe to run again from its `jobs/<name>.cmd` record; `journalctl --user -b -1` tells how the last boot ended if you need to know.
- **A job that ended while nobody watched.** Read its flag and the end of its log, then do what the state file's "Jobs in flight" row says. If the flag says `oom-kill`, run `budget.sh` before choosing the next cap; `journalctl -k -b | grep -i -E 'out of memory|oom-kill|killed process'` shows whether the whole machine was short of memory or only the job's cap was hit.
- **The state file is damaged.** `resume.sh` restores an empty file from `STATE.md.bak` and warns about one that was cut off. After a restore, check the newest job flags and the newest files of the work against it: the backup can be one step behind.
- **The user wrote while you were stopped.** Their message outranks the plan. Copy it into "The user's later instructions" word for word, then act on it.

## Ending a run

- **Done.** Verify the definition of done on the real result. Set `STATUS: DONE: <one line>`. `CronDelete` layer 1. Disable the watchdog task. `relaunch.sh off` if the relauncher was on (its checker would also end by itself at its next look, now that the run is closed). Write the final report (SKILL.md, "Finishing the work"). Send one notification if the session has the tool. Offer the watchdog task's deletion in the report.
- **Stopped early because only the user can unblock it.** The same steps with `STATUS: STOPPED: <what is needed>`; the report leads with what is needed from them and how to continue afterwards ("say resume").
- **Stopped at the user's word.** `stop.sh --all`, unless they want running jobs to finish; then the same steps.
- A run that has ended can be taken up again: set STATUS back to WORKING, arm both layers again (they were removed) and the relauncher if the user wanted it, run `resume.sh <id>`, and if the user is leaving again, the wake, `go.sh` and the line at the end of that turn.

## Sessions outside the desktop app

In a terminal or an IDE there are no scheduled tasks and no `mcp__ccd_session_mgmt__` tools.

- Layer 1 works as described. Layer 2 does not exist: write "watchdog task none: no scheduled tasks in this session" on the Auto-resume line, and tell the user before the line that if the terminal closes or the machine restarts, the work stays stopped until they open the session again (`claude --resume`) and say "resume". Running Claude Code inside tmux or screen keeps a closed window from ending the session; that is a suggestion for the user, made before the line.
- Without `get_session` and `get_usage`, ask the user for the permission mode and what their usage looks like, or read what the session itself shows. `init.sh` takes the session id from the skill text; `--main` and `--limits` are not needed.
- The hooks, the state file, the job tools and the commitment work the same.

## What earlier long runs taught

These are the cases the rules come from.

- A usage limit stopped a session in the morning of its first day and nothing restarted it; the user found it three days later. With both layers armed, later runs came through three limit stops of two to four hours, two compactions and a day-long job without losing a job or a decision.
- One session was compacted four times. Each summary kept the outline and lost details; the state file kept them.
- Watchers written as shell loops (`until [ -f done ]`) waited for flags of jobs that had been stopped and relaunched under other names, and never fired. `watch.sh` also ends when the unit disappears.
- Follow-up steps queued as chained shell waits ran in the wrong order when a job finished late, and a job stopped from outside left no flag, because the flag was written from inside the job. One script run as one detached job, with a flag written by systemd, replaced the chains.
- A helper's "quick command", run straight from its shell, grew to 20 GB. The kernel killed it, systemd stopped the whole app, and the main session, four helpers and the user's other sessions were gone mid-work. Everything written to files survived; so did the session id and the helpers' conversations. Since then every command that runs a program has its own capped scope.
- Four watchers were armed as `(watch a &) (watch b &)` inside one background call. The call returned at once and nothing would have woken the session. One watcher call per Bash call, with `run_in_background`, never `&`.
- An app crash came eight minutes into one session, caused by another session's runaway command, before any auto-resume layer existed. That session would have stayed dead until the user noticed. With other work on the machine the risk starts in the first minute, so layer 2 is armed in the first minutes.
- One watchdog task was saved in the app's default permission mode without anyone noticing, so a permission prompt could have stopped any of its runs. Read the mode in the result of the call that creates the task, and test a run.
- The scratchpad was cleared while a session sat at a usage limit, and the relaunch of a job whose script lived there failed with "No such file or directory". Job scripts live in the run folder or the project.
- A context window was 1,000,000 tokens before an app restart and 400,000 after it, at 90% full; a plan made for the larger window was wrong by more than half without any notice.
- Two long runs shared one machine and one plan without knowing of each other: the 5-hour window emptied twice as fast as either expected. `budget.sh` and `runs.sh` now show the other run; ask the user at the start how the two should share.
- Times written from memory into a log were wrong by up to an hour, once inside a line that carried a correct stamp. Only `log.sh` writes times.
- A session's first turn after a limit held five queued prompts and, in the middle of them, a message from the user with a new rule about the machine. Look for the user's message before acting on the scheduled ones.
