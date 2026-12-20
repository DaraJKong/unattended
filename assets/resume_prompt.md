# The auto-resume prompt (layer 1)

`scripts/init.sh` writes the text between the lines to `<run folder>/resume_prompt.txt` with the run folder and the
title filled in. Pass that file's text as the CronCreate prompt, unchanged. It is self-contained on purpose: it
may fire after a compaction, when little of the conversation is left. The cron job's id exists only after
CronCreate returns, so the prompt points to the state file for it.

---
[unattended auto-resume] Run "@TITLE@", run folder @RUN@. This is a scheduled check, not a message from the user. If several copies of this prompt arrived together, treat them as one. If a message from the user arrived with them, act on it first and copy it into STATE.md word for word.
1. Run @RUN@/resume.sh without arguments (called this way it also checks that the skill's hooks are still active). It checks the state file and shows STATUS, COMMITMENT, the user's instructions, the jobs and helpers in flight, the next step, the last log lines, the run's jobs and the machine. Do what its NOTE lines say. Read more of @RUN@/STATE.md when you need more than it shows.
2. If STATUS says DONE or STOPPED, remove this cron job with CronDelete (its id is on the Auto-resume line; CronList also shows it) and stop.
3. A job that is still running: compare its last log line with the rate STATE.md expects, and if it has no watcher, arm @RUN@/watch.sh for it (a Bash call of its own with run_in_background, no "&"). If it is on schedule and nothing else can be done meanwhile, say so in one line and end the turn.
4. A job that ended with no watcher to report it: handle its result as STATE.md says. A helper that a usage limit or an error stopped: continue it with SendMessage.
5. If the machine's load has changed since a job was launched (a new large process, little free RAM or disk, the GPU busy with someone else's work), lower your own use first.
6. If STATUS says WAITING, look whether what it waits for has cleared; if not, say so in one line and end the turn.
7. Otherwise carry on from "Next step".
If COMMITMENT says "made", the user was told they can go: ask them nothing and wait for nothing from them; decide, record the decision in STATE.md, and continue. Work under the unattended skill's session rules; if its text is no longer in context, invoke the skill again with the argument "resume".
---
