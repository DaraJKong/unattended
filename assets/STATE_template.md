# @TITLE@: state of this unattended run (the single source of truth for resuming)

STATUS: SETUP: <what is true now, what is running, what comes next. The first word is SETUP, WORKING, WAITING, DONE or STOPPED>
COMMITMENT: not made yet. The user is still here and questions may be asked. (go.sh writes this line; nothing else does.)

Auto-resume: cron job <TODO its id, or "none: why"> (planned minutes @CRON@); watchdog task <TODO its task id, or "none: why"> (planned minute :@WMIN@); app relaunch <TODO "on", or "off: why">; main session id @MAIN@
Started @DATE@ by <TODO the model, the app (desktop app or command line) and the session's permission mode>. Project folder: @PROJECT@. Run folder: @RUN@. Units: @PREFIX@-*
Fallback: <the last verified result, once one exists, and where it is>
Skill notes: <TODO "none", or each notes file and what it is for (a skill for this work, the unattended skill)> (if a file is named: add an entry whenever something happens that a skill should learn from, at the time it happens; references/skill-notes.md in the unattended skill says what and how)

Rules of this run, in short (the unattended skill has the full text; these lines are for a resume without it):
- Anything that runs code goes through @RUN@/run.sh (capped). Long or heavy jobs go through job.sh, each with watch.sh armed in the background. Stop jobs only with stop.sh. Look with jobs.sh and budget.sh before every launch.
- Update this file before every launch, long wait or helper. Log with log.sh "<text>" (it stamps the time; write no times from memory).
- Once COMMITMENT says "made": ask the user nothing and wait for nothing from them. Decide, record it under "Decisions made without the user", continue. A step that needs their approval and was not authorized stays undone: prepare it and list it under "Left for the user".
- Keep going until the definition of done is verified. Then STATUS: DONE, remove the cron job, disable the watchdog task, report.

## The brief (word for word)
<TODO the user's request, copied exactly>

## Questions and answers
<TODO each question asked at the start with its answer, word for word; and each answer taken from the brief or assumed instead of asked, marked "assumed">

## Limits and permissions
- Budget and deadline: <TODO "no budget limit and no deadline", unless the user said otherwise; then their words>
- The machine: <TODO the user's share of cores, RAM and GPU; standing until they change it. Without an answer: low priority, as if they are using the machine>
- Authorized for the whole run: <TODO what the user allowed: installs, network, commits or pushes, deletions, sending or publishing, spending>
- Not authorized (prepare, do not do): <TODO what they declined, and what this work may come to need that was not asked; or "nothing named">

## The user's later instructions (word for word, with the time)
- <e.g. 12-01 13:03 "please keep the CPU usage low": standing until the user changes it>

## Definition of done
- <TODO what must be true at the end, and how it will be verified on the final result>

## Session setup
- Tools in the run folder: job.sh, watch.sh, jobs.sh, budget.sh, run.sh, stop.sh, log.sh, go.sh, resume.sh; the user's share of the machine is in the file settings. Job scripts written for this run are kept in @RUN@/scripts, not in /tmp or a scratchpad.
- Measured at the start: <budget.sh summary>. Usage at the start: <the plan's windows with percent and reset time; the context window>
- Kinds of commands and tools run once while the user was here: <list>
- Told the user before they left: <what has to stay open, where progress shows, how to stop the run>

## Jobs in flight
| job | started | expected rate and end | what to do when it ends |
|---|---|---|---|

## Helpers in flight
| helper (agent id) | task | the files it owns | report file |
|---|---|---|---|

## Next step
1. <TODO the very next action, concrete enough to resume from cold>

## Plan
<the steps to the definition of done; tick them off as they are verified>

## Decisions (settled: a resumed session builds on these and does not reopen them)
- <date> <decision>: <why>

## Decisions made without the user (each with the other option, and how to switch)
- <date> <decision>: <the other option; how to switch>

## Left for the user (prepared, not done)
- <the step, why it was not done, and the one thing the user needs to do or say>

## Known issues, accepted
- <issue>: <why it is accepted>

## Log
(Append with log.sh "<text>", which stamps each line with the time from `date`. Add usage and context figures at milestones. This section stays last in the file.)
