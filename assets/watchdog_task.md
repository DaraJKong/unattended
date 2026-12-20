# The watchdog task (auto-resume layer 2, Claude desktop app)

`scripts/init.sh` writes the text between the lines to `<run folder>/watchdog_prompt.txt` with the run folder and
the title filled in. It fills the two blanks, `<MAIN_SESSION_ID>` (three places) and `<LIMIT_WINDOWS>`, from its
options `--main` and `--limits`. Without those options the blanks stay, `init.sh` says so and `go.sh` refuses the
commitment: run `init.sh` again with them (it changes nothing else).

Create the task with `mcp__scheduled-tasks__create_scheduled_task`, in the turn the user's own message started
(a task created there can inherit the session's permission mode; one created in a later, scheduled turn may not):
- taskId: `unattended-<slug>-watchdog`
- title: `<title> watchdog`
- cronExpression: the one `init.sh` printed for layer 2, hourly at the watchdog's own minute (the state file's
  Auto-resume line has that minute too). It is not one of layer 1's two minutes. The app shifts a recurring task
  by up to about 15 minutes.
- description: `Hourly check that the unattended run "<title>" is still working; nudges its session when it has stalled.`
- prompt: the text of `watchdog_prompt.txt`, unchanged. `--main` is this session's id from
  `mcp__ccd_session_mgmt__get_session` with "self" (an id like `local_…`). `--limits` lists the labels that
  `mcp__ccd_session_mgmt__get_usage` shows for the windows that can stop the main session (for example
  "5-hour limit; Weekly · all models"): a fresh run cannot work them out. Leave out a window that counts another
  model than the main session's, or the watchdog would stand down for a limit that does not stop the session.
- no `model` in this call: the task then runs on the app's default model, which is the rule. The tool wants a
  model set only when the user named one. If the user has set a usage limit or asked to save usage, offer them a
  small model for this task (a watchdog run reads one file and calls three tools); when they say yes, set it
  afterwards with `update_scheduled_task`, which keeps the task's permission mode.

Afterwards:
- Read the result: it says in which permission mode the task was saved. Tell the user which one it has; only they
  can change it (Edit on the task's page).
- Test it once with `mcp__scheduled-tasks__run_scheduled_task` while the main session is working, then look at the
  run with `mcp__scheduled-tasks__list_task_runs`. "succeeded" with the answer "Main session is working." is the
  result you want. "needs_input" means the run stopped at a permission prompt: ask the user to open that run and
  allow its tools for the task, then test again. A watchdog that stops to ask is no watchdog.
- The 35 minutes in step 3 are a little more than layer 1's cycle: while the cron job is alive, the watchdog finds
  a recent turn and stays quiet, wherever the two schedules fall.
- Step 5 names `mcp__ccd_session_mgmt__send_message` first: watchdogs have used it unattended for days, and it
  delivers the message as a turn of the target session. The app prefers the newer `SendMessage`, which holds a
  message for the user's approval when the two sessions run in different permission modes; an unattended nudge
  cannot wait for that. So the prompt falls back to `SendMessage` only where the older tool no longer exists, and
  the fallback works only if the task has the main session's permission mode.
- When the watchdog finds the main session waiting for input (state `needs_input`), it cannot answer for the user.
  It sends them one notification, if it has the tool, and stops.
- At the end of the run, disable the task with `update_scheduled_task` (`enabled: false`). Offer the user its
  deletion in the final report: deleting a task that has run also archives the sessions of its runs, so that is
  their call. Before deleting anything, check the task's name and its enabled flag: the list may hold another
  run's live watchdog.

---
You are the watchdog for a long unattended Claude Code session in the Claude desktop app. It is doing this work: "@TITLE@". Its state is in @RUN@/STATE.md, and the user asked for the work to continue through usage-limit pauses, errors and app restarts without them. Use as few tool calls as possible. Do none of the work yourself, and change nothing except by sending the one message in step 5.

1. Read the first 12 lines of @RUN@/STATE.md. If the STATUS line begins with "STATUS: DONE" or "STATUS: STOPPED", reply "The run has ended; nothing to do." and stop.
2. If these tools are deferred, load them with ToolSearch "select:mcp__ccd_session_mgmt__get_session,mcp__ccd_session_mgmt__get_usage,mcp__ccd_session_mgmt__send_message,SendMessage,PushNotification".
3. Call mcp__ccd_session_mgmt__get_session with session_id "<MAIN_SESSION_ID>". If the session is archived or not found, reply so and stop. If its state is "needs_input", it waits at a question or a permission prompt that only the user can answer: when lastActivityAt is less than 90 minutes ago and you have the PushNotification tool, send one notification saying "The unattended run @TITLE@ is waiting for your answer in the Claude app"; then reply so and stop. If isRunning is true, or lastActivityAt is less than 35 minutes ago, reply "Main session is working." and stop.
4. Call mcp__ccd_session_mgmt__get_usage. If one of these windows is at 100%: <LIMIT_WINDOWS>, reply "Limit still active until <its reset time>." and stop.
5. Send the text under MESSAGE below, and nothing else, to the main session with mcp__ccd_session_mgmt__send_message (session_id "<MAIN_SESSION_ID>"); if that tool is not available, send it with SendMessage (to "<MAIN_SESSION_ID>"). Then reply in one line with what you found and did, and stop.

MESSAGE
[unattended watchdog] This session has been idle and the run "@TITLE@" is not done. Invoke the unattended skill with the argument "resume" (after a restart of the app this also brings its hooks back), then continue from the next step in @RUN@/STATE.md. If you are only waiting for a running job that has a watcher armed, answer in one line and end the turn. Run CronList, and if the auto-resume cron job is missing, create it again from @RUN@/resume_prompt.txt. If the state file says the commitment is made, ask the user nothing and wait for nothing from them.
---
