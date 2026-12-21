# unattended

A [Claude Code](https://code.claude.com/docs/en/overview) skill for work that should keep going while you are away: overnight, while you do something else, or until it is finished.

A long session tends to stop for reasons that have nothing to do with the work: a usage limit, a server error, a permission prompt nobody answers, a job that used up the memory, an app that closed. Then it sits there until you come back. With this skill, Claude asks its questions first, protects the session against those interruptions, and then tells you in one line that you can go.

## How a run goes

1. **You start it** with `/unattended <the work>`. Claude looks at the work and asks what only you can answer: a budget or a deadline, what it may install, push or delete, how much of your machine it may use.
2. **Claude sets the session up** and runs each kind of command once, so that permission prompts come up while you can still answer them.
3. **You get the line:** **YOU CAN GO NOW. I HAVE EVERYTHING I NEED AND WILL NOT STOP TO ASK OR WAIT FOR YOU.**
4. **From then on Claude asks you nothing.** It settles open questions itself and writes each decision down with the alternative. Permission prompts are declined, never approved; what would have needed your approval is prepared and left for you.
5. **At the end you get a report:** what was done, how it was checked, what was decided without you, and what is left for you.

You can write to the session at any time. Your message comes before its plan.

## What it handles

| What happens | What keeps the work going |
|---|---|
| A usage limit, a server error, a turn that ended early | A check inside the session, about every 30 minutes |
| The app restarts or crashes | An hourly watchdog task in the desktop app, once the app is open again |
| The app closes | If you allow it, a timer that opens it again |
| A job fails, runs out of memory or is about to fill the disk | Each job runs in a systemd service of its own, with a memory cap and a disk guard, and wakes Claude when it ends |
| The conversation is compacted | A state file that every resume starts from |

## Requirements

- Claude Code on Linux with systemd user services, bash and coreutils.
- The Claude desktop app, for the hourly watchdog and for reopening the app. In a terminal the rest works, but if the terminal closes, the work waits until you open the session again and say "resume".

It is developed and used on Pop!_OS 24.04 (COSMIC, systemd 255). Without systemd, on macOS for example, the job tools refuse to run; that case is untested.

## Install

```bash
git clone https://github.com/DaraJKong/unattended.git ~/.claude/skills/unattended
```

New Claude Code sessions then have `/unattended`. To update:

```bash
git -C ~/.claude/skills/unattended pull
```

A run that is already under way keeps the job tools it started with.

## Use

```
/unattended port the test suite to pytest and get it green
/unattended resume
```

- **See the progress:** `<project>/.unattended/<run>/STATE.md` says where the work stands and what comes next.
- **Stop a run:** tell Claude to stop. From a terminal, `<project>/.unattended/<run>/stop.sh --all` stops the run's jobs, but not the session.
- **Keep notes for a skill:** add "skill notes" to the request, and Claude records what a skill for this kind of work, or this skill itself, could learn from the run.

## Before you leave it alone

- **The computer has to stay on, awake and online, with the app open.** Running jobs survive the app closing, but not a shutdown, a reboot or a logout.
- **Your permission mode decides what gets done.** In a mode that asks before every command, little will happen: after the line nobody is there to answer, so the prompts are declined. Only you can change the mode.
- **It uses your plan.** Every scheduled check costs a short turn, and several subagents at once can empty a usage window in an hour or two. If you want a limit, say so when Claude asks.
- **Memory caps do not cover the GPU.** GPU work needs a limit of its own.
- **An app that hangs without closing is not noticed.**
- **Reopening the app has been tested, but has not yet happened after a real crash.** [Setup and resuming](references/setup-and-resume.md) says what was tested and how.

## What it puts on your machine

This skill runs commands and declares hooks, so here is what to expect:

- **In the project:** `.unattended/<run>/` with the state file, the job logs and the run's tools. It keeps itself out of git.
- **In `~/.local/state/claude-unattended/`:** the hook script, a list of runs, and the app relauncher if you use it.
- **Hooks,** in sessions where the skill was invoked: at the end of a turn, on tool calls and on permission prompts. They do nothing until a run has recorded that you can go. They can refuse or decline, never approve.
- **systemd user units** named `ua-<run>-…` for the jobs, at low priority and, unless you say otherwise, with at most a quarter of your cores each.
- **Two schedules:** the check inside the session, which Claude removes when the run ends, and the desktop app's task `unattended-<run>-watchdog`, which it disables.
- **Only if you allow it:** `claude-unattended-relaunch.timer`, which opens the app again while a run is open.

It leaves your Claude Code settings, your permission mode and your power settings alone.

## Uninstall

End any open run first. Then:

```bash
systemctl --user stop claude-unattended-relaunch.timer    # only if you allowed reopening the app
rm -rf ~/.claude/skills/unattended ~/.local/state/claude-unattended
```

Delete the `unattended-…-watchdog` tasks in the desktop app, and the `.unattended/` folders in your projects when you no longer need their logs.

## Working on the skill

- `SKILL.md` is what Claude reads when the skill starts.
- `references/` has the details, read when they are needed: [setup and resuming](references/setup-and-resume.md), [jobs and the machine](references/jobs-and-machine.md), [limits, context and helpers](references/limits-context-helpers.md), [skill notes](references/skill-notes.md).
- `scripts/` has the tools. Each run gets its own copies.
- `assets/` has the templates for the state file and the two resume prompts.

To edit the skill in place, clone it anywhere and link it from the skills folder:

```bash
ln -s "$PWD" ~/.claude/skills/unattended
```

Every saved edit and every branch switch is then live at once, so try larger changes in a separate `git worktree`.

## Related skills

- [unattended-short-film](https://github.com/DaraJKong/unattended-short-film): Claude makes an original animated short film of its own in a session of many hours, protected the same way. This skill was built from it.
- [score-studio](https://github.com/DaraJKong/score-studio): Claude composes music of its own as written notation, and judges it without hearing it. In a run, its renders go through this skill's detached jobs like any other heavy work.

## License

[MIT](LICENSE)
