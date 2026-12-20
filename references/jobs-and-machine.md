# Jobs and the machine

The details behind session rules 1, 2, 5, 6 and 8 in SKILL.md. Auto-resume, the hooks and resuming are in `setup-and-resume.md`; usage limits, your own context and helpers are in `limits-context-helpers.md`.

## Contents
- The tools in the run folder
- Options of job.sh
- Reading a done flag
- Watchers and monitors
- Jobs that are safe to kill and to run again
- Memory
- CPU
- GPU
- Disk
- A load that changes while a job runs
- Other programs, other runs, and services
- What the user may close
- Machines without systemd
- Checks that lied, and shell slips

## The tools in the run folder

`init.sh` writes them with the run's folder, unit prefix and settings fixed in them, so they work from any directory. `R` stands for the run folder, `<project>/.unattended/<slug>`.

```bash
$R/budget.sh                                   # cores, load, free RAM, swap, GPU users, disk, other runs
$R/job.sh build 3G -- make -j4 all             # a detached job named "build" with a 3 GB cap, in the project folder
$R/watch.sh build                              # as a Bash call of its own with run_in_background: true
AFTER=build $R/job.sh tests 2G -- bash scripts/run_tests.sh    # starts when "build" has succeeded
RETRY=2 MAXTIME=6h $R/job.sh crawl 1500M -- python tools/crawl.py --resume
$R/run.sh python tools/check.py data/          # one command, in the foreground, in its own capped scope
MEM=6G $R/run.sh npm test                      # the same with a larger cap
$R/jobs.sh                                     # this run's units with their last log line, and every done flag
$R/stop.sh build                               # stop your own job; stop.sh --all for everything of this run
$R/log.sh "build green; starting the test job"   # a stamped line at the end of STATE.md
```

- `job.sh` runs the command in the project folder (set `DIR=<folder>` for another), so relative paths in the command start there. `run.sh` keeps the directory you are in.
- Both take their defaults from `$R/settings`: the CPU quota per job or command, `run.sh`'s memory cap, and the free-disk minimum. A value set in front of a call wins for that call. The file is the user's share of the machine in one place (rule 8): change it when they change the share.
- Read the line `job.sh` prints at a launch. It is the only place the real caps are shown.
- Job names that start with a letter keep the watcher's arguments unambiguous: `watch.sh` reads a number in the last place as its maximum hours, unless a job of that name exists.
- The originals with their full comments are in `$R/lib/` (copies, so a run keeps the versions it started with, whatever happens to the skill's folder meanwhile). `REFRESH=1 init.sh ...` replaces the copies and wrappers with the skill's current ones and keeps the state file and the settings.

## Options of job.sh

Set them in front of the call. They are read by the launcher and are not passed on to the job.

- `AFTER=<job>[,<job>]`: the unit starts at once, so it can be watched at once, but its command waits until each named job has written a done flag that says success. If one of them fails or vanishes, this job ends with status 90 and `note=after-failed`, and its command never runs. Start the jobs it waits for first. It makes "one heavy job at a time" a one-liner.
- `RETRY=<n>` and `RETRY_WAIT=<seconds>` (default 60): run the command again when it fails, up to n more times. For commands that are safe to run again. It gets a job past a passing fault (a network error, a busy lock) while the session is paused and cannot relaunch it. A command that was killed, by the memory cap or by a stop, is not retried.
- `MAXTIME=<time>` (for example `6h`): systemd stops a job that runs longer, so a hung job ends with `result=timeout` instead of sitting there for days. The time spent waiting for `AFTER` counts.
- `DISK_MIN=<megabytes>` (default from the settings, 2048): with less free space where the job works or logs, the job is not started (exit 5); a running job is stopped with status 75 and `note=disk-low` before the disk is full. `0` switches the guard off.
- `LOG_MAX=<megabytes>` (default 2048): a job whose log passes it is stopped with `note=log-too-big`. A job that prints without end fills a disk in minutes.
- `JOB_ENV="NAME OTHER=value"`: variables for the job. systemd starts the unit with an environment of its own (PATH, HOME, PYTHONUNBUFFERED=1), so a variable written in front of `job.sh` never reaches the command: `DEBUG=1 job.sh ...` changes nothing. Name it in `JOB_ENV`, or put `env DEBUG=1` inside the command.
- `CPUQ=<quota>` (`400%` is four cores), `SWAPMAX` (default 512M), `OOMADJ` (default 500: under memory pressure the job dies before the user's programs), `VENV` (a virtualenv whose `bin/` goes first on PATH; the project's `.venv` is found by itself), `INHIBIT=1` (hold a systemd sleep-and-idle inhibitor while the job runs; a help against automatic sleep, not a guarantee: `setup-and-resume.md`, keeping the machine awake).
- The command is run as given, without a shell. For a pipeline or several steps use `bash -c '...'` or, better, a script file in `$R/scripts/`.
- Exit status of the launch itself: 0 started; 2 usage error; 3 a job of that name is already running; 4 an `AFTER` job is unknown or failed; 5 too little free disk; 6 no systemd user services here.

`run.sh` takes `MEM` (default from the settings: an eighth of the RAM, between 1 and 8 GB), `SWAPMAX` (256M), `CPUQ`, `OOMADJ` and `VENV`. It returns the command's exit status; 137 means the command was killed, as a rule by the cap. The default cap is a ceiling against runaway growth, not a working size: work that needs more than about 1 GB belongs in a job.

## Reading a done flag

`$R/jobs/<name>.done` holds one line, written by systemd when the unit stops for any reason. `$R/jobs/<name>.log` has the output, and `$R/jobs/<name>.cmd` the launch line, for a later relaunch.

- `result=success code=exited status=0`: the job finished.
- `result=exit-code code=exited status=N`: the command failed with status N. Read the log.
- `result=oom-kill`, or `note=died-of-KILL` with status 137: the job reached its memory cap. Run `budget.sh`, then raise the cap or lower the load.
- `result=timeout`: it ran past `MAXTIME`.
- `code=killed status=TERM`: something stopped it: you, a shutdown, another agent. systemd calls this `result=success`, which is why the watcher reports any flag that is not "exited with 0" as not finished.
- `note=disk-low`, `note=log-too-big` (status 75): the job's guard stopped it. Make room, or find out what it prints, before a relaunch.
- `note=after-failed` (status 90): a job it waited for did not succeed; its own command never ran.
- No flag and no unit: the job was lost with the machine (a reboot, a logout) or the flag could not be written (a full disk). `watch.sh` reports this as "vanished" with exit 3.

## Watchers and monitors

- `watch.sh <name>...` in the background gives one notification when the jobs end. Exit 0: all succeeded. 1: one failed (the output says how, in plain words). 3: a unit vanished without a flag. 4: still running after the maximum wait (default 8 hours; give another as the last argument): check the job and arm the watcher again. 5: the log has not grown for `STALL_MIN` minutes (only when you set it; a job still waiting for its `AFTER` jobs does not count).
- With several names it exits at once when one job fails, and names the jobs that are still running so that you can arm a watcher for them again.
- One watcher call per Bash call, with `run_in_background: true` and no `&`. A call that backgrounds the watcher itself returns at once, reports nothing, and leaves the session with nothing to wake it. A foreground wait works only for short jobs: the Bash tool's longest timeout is ten minutes.
- For a stream of events (each finished item of a long batch) use the Monitor tool with a filter that also matches failure (`Traceback|Error|Killed|FAILED`). A filter that matches only success stays silent through a crash.
- After a resume, `jobs.sh` lists the running units: arm a watcher for each that has none. A second watcher on the same job does no harm. It also lists capped commands still running under the run's prefix; one left behind by a stopped session or helper is yours to stop, once you have checked that nobody waits for it.
- A job that is alive may still be far too slow. `jobs.sh` prints each running job's last log line and its age; compare it with the rate you wrote into the state file. One scheduled check found a job running 23 times slower than planned nine minutes in, only because it read the rate.

## Jobs that are safe to kill and to run again

A long run will lose jobs: to a memory cap, a reboot, a full disk, a stop. What makes that cheap:

- **Resume from what exists.** A job that works through many items writes each result to its own file and skips the ones already there. Then a relaunch costs the item in hand, `RETRY` is safe, and a job can be swapped at an item boundary.
- **Write, then rename.** Write an output under a temporary name and rename it when it is complete. A half-written file with the final name looks finished to the next step.
- **One script for one chain.** Steps that follow each other run best as one script with `set -euo pipefail` that prints a final marker, run as one job with one done flag. Chains of shell waits between separate jobs ran out of order when a job finished late.
- **A line per unit of progress** in the log, with a figure (items done, a rate). It is what the scheduled check compares against the plan.
- **Inputs read once.** A job that loads code or data lazily picks up an edit made an hour in, for the later items only. Read every source at the start, and do not edit what a running job reads.
- **A record in the state file.** For each job in flight: what it should produce, the rate you expect, and what to do when it ends. A resumed session knows nothing else about it.
- **A relaunch after a pause** starts from `$R/jobs/<name>.cmd`. A script the job needs must still exist: keep it in `$R/scripts/` or in the project (rule 5).

## Memory

- An out-of-memory kill of any process inside the Claude app's own systemd scope stops the whole app: every session, every helper, the user's other sessions. That is why heavy work is a detached unit and why every command that runs a program goes through `run.sh`. The crash that taught this came from a "quick" command, not from a heavy job: one bad input made it ask for 20 GB.
- Sizing a cap: run a short test, note the peak (`jobs.sh` shows current and peak memory of a running unit; `/usr/bin/time -v` gives it for a command), then cap = parallel workers × peak × 1.3, with the sum of all caps under the ceiling `budget.sh` suggests.
- Run `budget.sh` just before each launch. Other programs change what is free from hour to hour: a job planned with a 6 GB cap had to be relaunched at 1.8 GB because another program had grown meanwhile.
- The tools raise the job's OOM score and cap its swap. That is the part that protects the other programs: when the whole machine runs short, your job goes first and cannot push the user's programs into swap.
- When a job hits its cap: read the flag, look at `budget.sh`, then choose between a higher cap (if the room is there), fewer parallel workers, or smaller pieces. `journalctl -k -b | grep -i -E 'out of memory|oom-kill|killed process'` shows whose process was killed and in which unit.

## CPU

- Jobs and capped commands run at nice 19 with low CPU and I/O weights and a quota. The default quota is a quarter of the cores, at least one. What the user feels is the sum over everything running at once, so with several jobs give each a smaller quota.
- Many tools take every core they are offered (compilers, encoders, test runners, numeric libraries). The quota throttles them, but their thread count is better set to match it (`-j`, `--threads`, `OMP_NUM_THREADS` through `JOB_ENV`): a tool running 24 threads on a three-core quota wastes its time switching.
- When the machine is busy, do less at once and check on small samples before running the full thing.

## GPU

- `budget.sh` lists who is on an NVIDIA card. `MemoryMax` does not cap GPU memory, and `nice`, CPU weights and quotas do nothing for GPU time: an unthrottled GPU job takes the whole card, and the user's desktop stutters.
- If the work needs the GPU and the user's share is less than all of it, the job needs a limit of its own: batch size and resolution for memory; a duty cycle (short units of work with pauses) or a frame or step rate limit for time. Build it before the first long job, not after the user complains.
- Measure a limiter over a minute or more of steady running, on the real job. Short tests lie: at a low duty a card can drop into a slower clock state, so a quarter share once cost twelve times the full-speed time, not four.
- Make any "be gentle" mechanism report itself in the first lines of the job's log (the share, what it detected), and read those lines when the job starts.
- Other people's work on the card is not yours to unload or stop without the user's word, given at the start and recorded.

## Disk

- `budget.sh` shows the free space where the work happens and where Claude Code keeps its own files; a full disk there stops the session itself. Below `DISK_MIN`, jobs do not start and running ones are stopped.
- When the disk runs low: find what this run wrote (logs in `$R/jobs`, caches, intermediate results, old versions of outputs) and delete only that, starting with what can be made again. Files you did not create are not yours to delete, whatever their size; if they hold the space, set STATUS to WAITING, name the disk in the state file, and let the scheduled check look again.
- Plan before a job that writes a lot: estimate its output, compare it with the free space, and decide which versions to keep.
- After a full disk, check the state file (`resume.sh` does) and any file that was being written at the time.

## A load that changes while a job runs

- A twelve-hour job has no "next launch" at which `budget.sh` would run again. The scheduled check runs it every half hour beside `jobs.sh`: if the picture has changed since the launch (a new large process, free RAM under the margin, the GPU busy with someone else's work), lower your own use first, then note it for the user.
- A ceiling that can be changed while the job runs costs five lines: a one-number file that the job reads again every so often. Without it, every change of share means stopping and restarting a long job.
- Outputs per item and a log line per finished item make it possible to swap a job at an item boundary at a loss of seconds.

## Other programs, other runs, and services

- The user's programs, other Claude sessions and other unattended runs (`budget.sh` and `runs.sh` list those) share the machine and the plan. Leave them their share; never stop, slow or reconfigure them. If one of them makes your work impossible, that is a wait, or a line under "Left for the user".
- A tool that starts its own daemon (a container engine, a database, a model server) runs outside your caps. Note in the state file what you started and how to stop it, limit it with its own options where it has them, and stop it at the end of the run.
- Installing software: into the project's own environment where the brief implies it; system-wide only with the user's word from the start.

## What the user may close

Say this before the line, so that they do not have to ask:

- Detached jobs are systemd user units outside the app. They go on when the app is closed or quit, until the user logs out or the machine shuts down.
- The session, its watchers and the layer-1 cron job live in the app. Closing it pauses the work between jobs until it is open again; then the watchdog brings the session back.
- The computer has to stay on, awake and online for the session to work. A closed laptop lid sleeps unless the user's settings say otherwise.

## Machines without systemd

`init.sh` warns when `systemd-run --user` is not available (macOS, some containers, some remote shells), and `job.sh` and `run.sh` then refuse to run rather than run without a cap. This case has not been tested in a real run; treat what follows as a starting point and tell the user before the line that the memory protection is missing.

- Everything else works: the state file, `log.sh`, both auto-resume layers, the hooks, the commitment. Record the commitment with `go.sh --force "no systemd on this machine"`.
- Start a long job so that it outlives the turn and leaves a flag: `nohup sh -c '<command>; echo $? > <run folder>/jobs/<name>.done' > <run folder>/jobs/<name>.log 2>&1 &`, note its PID, and wait for the flag in a background Bash call that also ends when the PID is gone.
- Nothing caps memory, so run one heavy thing at a time, keep parallelism low, and prefer small pieces.

## Checks that lied, and shell slips

- `pgrep -f 'pattern'` inside a Bash tool call matches the call's own command line whenever the pattern appears anywhere in it. Check for a unit by name (`systemctl --user is-active`), not for a process by pattern.
- A job that is alive is not a job that is on schedule (see Watchers).
- A variable written in front of `job.sh` never reaches the job (see `JOB_ENV`).
- Quoting awk or nested quotes inside `bash -c` inside a unit goes wrong easily. A small script file in `$R/scripts/` avoids the problem and is there for the relaunch.
- A build step that quietly falls back to a stale input produces an old result with a green status. Before a long job, check that its inputs contain your change.
- `tail -2 a.log b.log` fails in GNU tail; with several files write `tail -n 2`.
- Times written from memory into the log have been wrong by up to an hour. Only `log.sh` writes times.
