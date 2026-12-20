# Notes for a skill

Read this when the user asked for skill notes: at the start, to set the files up, and again after a compaction, before the next entry.

## What the user is asking for

"Skill notes", "notes for a skill", "gather info for a future skill", "gather info to later improve this skill", or words to that effect: the user wants a record, kept while the run goes on, from which a skill can later be written or improved. Whoever does that has not seen this conversation and may be a model starting from nothing, so the notes have to stand alone. They serve one or both of two readers:

- **The author of a skill for this kind of work** (a new skill, or an existing one that this work uses). They need to know how the work is done well: the path that worked, what failed, what the user wanted.
- **The author of the unattended skill itself.** They need to know where its text and its tools helped, failed or were silent in a real run.

If the user's words do not say which, ask in the first round; "both" is a fine answer. Ask in the same round where to save the notes. Their words can also settle it ("skill notes for both, in the project folder"), and then there is nothing to ask. Without a request for notes, keep none and do not ask.

If the request comes after the line, in a later message, do not ask: use the project folder and the file names below, keep both kinds unless their words say otherwise, record it on the state file's line, and tell them in one sentence what you chose.

## Setting up

- **Where.** The recommended first option is the project folder; the run folder (`.unattended/<slug>/`, kept out of git) and a path of the user's own are the others. One file per reader: `SKILL_NOTES.md` for the work, `UNATTENDED_NOTES.md` for this skill. If the user names a single file, keep both kinds in it under a heading each.
- **A file that exists already** holds notes of an earlier run, maybe by another model: add a new dated section at its end and change nothing above it.
- **The head of a new file or section:** what the notes are for, the run's title and start, the project, the model writing them, and the kinds of entries used (below).
- **Record it.** Write the files' paths and what each is for on the state file's "Skill notes" line. `resume.sh` shows that line at every resume, which is how a session that has lost its memory knows to go on with the notes.
- The notes are the user's files. In a repository, leave them out of the work's commits unless the user wants them in.

## When to write

Write an entry when the thing happens, not at the end. A compaction keeps a summary, and an entry written three hours later has lost the command, the figure and the error text, which are the parts a skill author needs. Moments that call for an entry:

- something failed, surprised you, or took far longer or more usage than expected;
- a choice between real alternatives, and why you chose as you did;
- a check that caught a real problem, and a check that passed something broken;
- the skill's text or the brief was unclear, wrong, silent on the case, or impossible to follow as written;
- a tool misbehaved, raised a false alarm or lacked an option;
- an interruption (a limit, an error, a compaction, a restart) and how the resume went;
- the user corrected something or stated a preference;
- a rule or a tool visibly prevented a loss: later editors need to know what must not be cut.

At milestones, add one line of figures (time spent, usage, context), so that costs can be reconstructed.

## How to write an entry

- A heading with the time from the clock (`date`, never from memory), a kind and a short title: `### 12-07 17:20 [gap] The test runner needs the network`.
- Kinds: `[worked]` the skill or the method did its job; `[gap]` it does not cover the case; `[wrong]` its text says something false; `[friction]` covered, but costly or unclear; `[idea]` a possible change; `[tip]` worth passing on; `[cost]` figures.
- Then what happened, what you did, and what it suggests, in that order. Facts first: the exact command, figure, error text and file, and the words of the skill or brief that were in play, quoted with their section. Keep the suggestion apart from the facts, and mark a guess as a guess.
- Each entry stands alone: a reader who opens the file at that heading understands it.
- Quote the lines of a log that matter and give the log's path, instead of pasting it.
- Nothing secret or personal: no keys, tokens, passwords, addresses or private content of the user. Describe instead ("the API key was missing").
- The notes are not a second state file and not a diary of the work: the state file and the final report cover what was done.

## What a skill for this kind of work needs

- The path that worked, as steps in order, with the tools, commands and parameters that mattered and why each step is there.
- What was tried and dropped, and why, so that the next author does not send a model down the same road.
- How "done" was verified: the checks that caught real problems, and those that were blind.
- What the user decided, preferred or corrected, in their words. These become the skill's defaults and its questions.
- What belongs to this project only, and what is general. A skill should carry the general part.
- Scripts and templates written for the run that a skill could bundle: where they are, what they assume.
- Sizes: how long the steps took and what they cost in usage, memory and disk; where a helper earned its cost.
- What someone new to this work would get wrong first.

## What the unattended skill needs

- Each interruption: what it was, what caught it (which layer, hook or watcher), how long the work stood still, what was lost, and what the state file lacked at the resume.
- The start: the questions asked and the rounds they took; a question that should have been asked, found out later; a question that was a waste.
- Each decision made without the user that they later reversed, or would likely have wanted to make themselves.
- Where the skill's text was unclear, wrong, silent or not followed, and why (not in context after a compaction, impractical, contradicted elsewhere).
- Each time a hook acted, rightly or wrongly.
- What the machinery itself cost: scheduled checks, watchdog runs, reading again after a compaction.
- What you did that the skill does not mention and should.

## At the end

Add a last section, "Summary for the skill's author": the five to ten points that matter most, in order, each pointing to its entry, and what you would change in the skill's text if it were yours to change. Name the notes files in the final report.
