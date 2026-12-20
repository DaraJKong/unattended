# Usage limits, your own context, and helpers

A long run is limited less by the machine than by the plan's usage limits and by the main session's own context. This file holds what earlier long runs measured and what worked. The figures come from runs of one to two days with many helpers; take them as orders of magnitude.

## Contents
- How a limit arrives
- The plan's windows
- A budget or a deadline from the user
- Planning around a limit
- Your own context is a budget
- Compaction
- Helpers: when they earn their cost
- Briefs and reports
- File ownership in parallel work
- A fresh helper, a continued one, or a fork

## How a limit arrives

- Sometimes with a grace notice: "[Usage limit reached; a short grace allowance remains, then this turn is cut off without warning. …]". Use the allowance to update the state file and stop cleanly. It also pays for running helpers, which get no notice.
- Sometimes with nothing. One cut came in the middle of a tool call's follow-up; another notice arrived together with a queued auto-resume prompt and two failure notices, in a turn that could not run. Both times the state file had been written a minute or two earlier, which is the reason for writing it before every launch of helpers or a long job.
- Detached jobs run on. Jobs have finished alone during a pause of hours, and their done flags told the story on return.
- Helpers fail with an error such as "You've hit your 5-hour limit · resets 4:50am". Their work so far is saved. After the reset, continue each one with SendMessage; a new agent would start from nothing.
- A one-shot CronCreate a few minutes after the stated reset resumes sooner than the 30-minute cycle.
- While the session is stopped, the recurring cron job keeps firing into it. On return the first turn can hold a pile of identical prompts; treat them as one. A real message from the user once sat in the middle of such a pile, with a new rule in it. Look for one before acting on the scheduled prompts.
- The watchdog's own runs fail inside a limit window too (within about a second); the first run after the reset gets through.

## The plan's windows

A plan can have several limits at once: a 5-hour window shared by all models, a weekly limit for all models, and a weekly limit for one model. `mcp__ccd_session_mgmt__get_usage` shows them all with percent used and reset time, whether extra usage is switched on, and the session's own context window. Read it at the start and at milestones, and put the figures into a log line. Helpers on another model spare one model's weekly limit, but not the shared window or the all-models week. Another long run on the same plan spends the same windows: with two at once, each window lasts about half as long.

## A budget or a deadline from the user

The default is no budget limit and no deadline: a usage limit is then only a pause, and the run takes the time it takes. Do not ration the work to avoid a limit, and do not waste usage either.

- **A usage or cost limit** ("stop at 80% of the week", "no extra usage", "at most this much"). Write it into the state file under "Limits and permissions" in their words. Read `get_usage` before each launch of helpers and at each milestone, and plan the remaining work against what is left. When the limit is reached, finish the step in hand, bring the work to its best verified state, and end the run with STATUS STOPPED and a report that says how far it got and what remains. If the plan is shared with another run, stop a little early and leave the rest to it.
- **A deadline.** Plan backwards from it: a first complete result early, improvements after. Name the fallback in the state file as soon as one verified result exists. Create a one-shot cron job some time before the deadline whose prompt says to wrap up and deliver what is verified. A limit pause can eat hours of a deadline: say before the line what happens if it does.

## Planning around a limit

- If a window is nearly spent at the start and resets soon, do the cheap single-context work first and start helpers after the reset.
- Fleets are what empty a shared window. Six helpers at once took one from 12% to 100% in 95 minutes; four took another from 22% to 95% in under two hours.
- Write the state file before every helper launch: that is when the cut comes.
- A watchdog cannot switch another session's model. If the user wants the work to carry on with another model when one model's week runs out, that is a question for the first round and a takeover to prepare then: the state file must be enough for a fresh session to continue from.
- For a pause of many hours or days, change the schedules (`setup-and-resume.md`, layer 1): hundreds of scheduled checks into an idle session cost real usage.

## Your own context is a budget

The main session fills up long before the work is done if it does everything itself. In earlier runs it stood at 46% of a million-token window after 55 minutes and 88% after six hours; in another at 60% after one hour. Nearly all of it was code written through tool calls, images read, and helpers' reports.

- Read your context figure at the first milestone. If a quarter of the window is gone in the first hour, change how the work is divided.
- Keep for yourself what needs the whole picture: the plan, the shared core, one piece done as the pattern, the briefs, the decisions. Give out what has clean edges, early.
- Every tool call reads the conversation so far again, so fewer, fuller calls cost less than many small ones.
- Keep bulky output in files: logs (read their tails), helpers' reports, long listings. Images are the bulkiest input and old ones are dropped first; write down what an image showed as soon as you have seen it.
- A short guide to your own work, written on the first day (how it is laid out, the conventions, the traps met so far), survives compactions and briefs every helper.
- The window can be smaller after a restart than before it. Read the figure again after every resume.

## Compaction

- After a compaction, Claude Code re-attaches the first 5,000 tokens of SKILL.md (the session rules, limits, resuming, finishing and the list of references) and none of the reference files. Read the state file, then the reference for what you are doing.
- Mark settled choices as settled in the state file. A session that resumes with little memory otherwise tends to reopen the design.
- What you concluded from something bulky (a long log, an image, a report) stays only where you wrote it down.
- The feel for the clock goes too: after a compaction a log line written from memory was forty minutes off. `log.sh` stamps the line; put no other times into its text.

## Helpers: when they earn their cost

Subagents are usually the largest cost of a long run. Measured on a large model: a helper that wrote a substantial part of the work used 600 to 715 thousand tokens; one that fixed a list of findings in its own files 200 to 450 thousand; an independent reviewer or verifier 190 to 270 thousand; a reader who only looked at the finished result about 200 thousand.

- They earn it where a fresh context adds something the author cannot: an independent review of the result, a reader who has not seen the brief, verification that fixes hold. The author's own work needs that most, and a "fixed" is a claim until someone has looked.
- They earn it for parallel work on separate files, and for bulky reading that would fill your own context.
- They do not earn it for measurements and quick checks, which cost less when you run the script yourself, or for work that needs the whole conversation to be done well.
- A review with a clear checklist held up on a smaller, cheaper model.
- One helper that does a job across the whole work reads the shared material once; four helpers that each do a quarter read it four times.

## Briefs and reports

- Brief each helper fully: the goal and what done looks like, the files it may read and write, what it should not read, `run.sh` as the only way to run a program and `job.sh` for long work, its memory budget, a scratch folder of its own, and the report format. A helper given a rule to remember breaks it on its first command; a helper given a wrapper does not.
- "Write your full report to <file>; your final message is a summary of about ten lines and the path." A report that exists only in the main session's context is gone at the next compaction.
- After the line, add: "Ask the user nothing. If a step needs an approval you do not have, prepare it and report it. Bring open choices back to me."
- Treat every report as a claim, and look at the result.

## File ownership in parallel work

- One writer per file. Each helper owns its files; shared files are frozen for the length of a round, and requests for shared changes come back in the reports and are applied once.
- If another agent may have changed a file, read it again before you edit it.
- A bug in a file a helper owns goes to that helper by SendMessage with the exact fix, not into the file behind its back.
- Anything that has to match across the parts belongs in shared code or data, even when one helper finds it. Two helpers once gave the same thing two different sizes.
- Helpers share the session's scratchpad folder; files of the same name have been overwritten. Give each helper a scratch folder of its own in the brief.

## A fresh helper, a continued one, or a fork

- A helper stopped by a limit or a server error continues with SendMessage and keeps its context.
- A second round with the same helper can also go by SendMessage: a short message with the new findings. It is quick, but every further round reads the helper's whole context again; helpers continued for several rounds ended at 400 to 450 thousand tokens.
- After two rounds, hand over instead: the helper ends its report with a note of about thirty lines on how its part is built, and a fresh helper starts from that note and a complete brief. Fresh helpers took less and found causes the long-running ones had missed.
- A fork of your own conversation carries all of it and reads it again at every step. With the main context at about 650 thousand tokens, three forks and two fresh helpers took a usage limit from about 7% to 100% in roughly 35 minutes; the two fresh ones cost far less per step. Fork only while the conversation is short; once it is long, brief fresh helpers, even though they must read the material themselves.
