#!/usr/bin/env bash
# Measure what the machine can spare right now, before choosing job counts and memory caps.
# Other programs (a browser, a game, a model server, another unattended run) change this from hour to hour, so
# measure before each heavy launch and at each resume, rather than once. Usage: budget.sh
#   UNIT_PREFIX  this run's unit prefix, so that other unattended runs on the machine can be told apart
#   DISK_MIN     megabytes of free disk under which a warning is printed (default 2048, as in detached.sh)
# It also prints the desktop's automatic sleep setting where it can read one (COSMIC, GNOME).
# On an NVIDIA card it also lists who is on the GPU. Memory caps, nice and CPU quotas do nothing there: a GPU job
# needs a limit of its own (see the skill's notes on sharing the machine).
PREFIX="${UNIT_PREFIX:-}"
DISK_MIN="${DISK_MIN:-2048}"
echo "cpu cores: $(nproc)   load (1/5/15 min): $(cut -d' ' -f1-3 /proc/loadavg)"
free -m | awk '
  /^Mem:/  { tot=$2; av=$7; printf "ram: %d MB total, %d MB available\n", tot, av }
  /^Swap:/ { printf "swap: %d MB used of %d MB\n", $3, $2 }
  END {
    margin = (tot * 0.15 > 4096) ? tot * 0.15 : 4096
    if (margin > tot / 2) margin = tot / 2
    s = av - margin; if (s < 0) s = 0
    printf "suggested ceiling for the SUM of all job caps: %d MB (available minus a %d MB margin)\n", s, margin
  }'
echo "largest processes (RSS):"
ps -eo rss=,comm= --sort=-rss | head -n 6 | awk '{ printf "  %6d MB  %s\n", $1 / 1024, $2 }'
if command -v nvidia-smi >/dev/null 2>&1; then
  nvidia-smi --query-gpu=name,memory.used,memory.total,utilization.gpu --format=csv,noheader 2>/dev/null |
    awk -F', ' '{ printf "gpu: %s, %s of %s used, %s busy\n", $1, $2, $3, $4 }'
  # Who is on the card (C = compute, G = graphics), largest first.
  procs="$(nvidia-smi pmon -c 1 -s m 2>/dev/null | awk '
    /^#/ { if (!hdr) { for (i = 2; i <= NF; i++) col[$i] = i - 1; hdr = 1 }; next }
    col["pid"] && col["fb"] && $(col["pid"]) ~ /^[0-9]+$/ && $(col["fb"]) ~ /^[0-9]+$/ {
      print $(col["fb"]), $(col["pid"]), (col["type"] ? $(col["type"]) : "?") }' | sort -rn | head -n 6)"
  if [ -z "$procs" ]; then
    procs="$(nvidia-smi --query-compute-apps=used_memory,pid --format=csv,noheader,nounits 2>/dev/null |
      awk -F', ' '$1 ~ /^[0-9]+$/ { print $1, $2, "C" }' | sort -rn | head -n 6)"
  fi
  if [ -n "$procs" ]; then
    echo "largest programs on the gpu:"
    printf '%s\n' "$procs" | while read -r fb pid type; do
      what="$(ps -o args= -p "$pid" 2>/dev/null | cut -c1-64)"
      case "$what" in
        python*|*/python*) cwd="$(readlink "/proc/$pid/cwd" 2>/dev/null)"; [ -n "$cwd" ] && what="$what  [in $cwd]" ;;
      esac
      printf '  %6d MB  %-3s  %s\n' "$fb" "$type" "${what:-pid $pid}"
    done
  fi
fi
# Free disk: here, and where Claude Code keeps its own session files (a full disk there stops the session itself).
disk_line() {   # <label> <path>
  df -Pm "$2" 2>/dev/null | awk -v label="$1" -v min="$DISK_MIN" 'NR == 2 {
    printf "disk free %s: %d MB (%s used)", label, $4, $5
    if ($4 + 0 < min + 0) printf "  WARNING: under %d MB; detached jobs will not start, make room first", min
    else if ($5 + 0 >= 90) printf "  (nearly full: watch what the work writes)"
    printf "\n" }'
}
disk_line "here" .
cfg="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
if [ -d "$cfg" ] && [ "$(stat -c %d . 2>/dev/null)" != "$(stat -c %d "$cfg" 2>/dev/null)" ]; then
  disk_line "for Claude's own files ($cfg)" "$cfg"
fi
# Does the desktop put the machine to sleep by itself when nobody touches it? Asleep, nothing runs (no session,
# no job, no schedule) and nothing in a run wakes it. This only reads the setting of the desktops it knows.
idle_sleep() {
  local v t out=""
  case "${XDG_CURRENT_DESKTOP:-}" in
    *COSMIC*)
      v="$(head -c 64 "${XDG_CONFIG_HOME:-$HOME/.config}/cosmic/com.system76.CosmicIdle/v1/suspend_on_ac_time" 2>/dev/null)"
      t="${v#Some(}"; t="${t%)}"
      if [ "$v" = "None" ]; then out="off on mains power (COSMIC setting)"
      elif [[ "$v" == "Some("*")" && "$t" =~ ^[0-9]+$ ]]; then out="after $((t / 60000)) min without input, on mains power (COSMIC setting)"
      fi ;;
    *GNOME*|*Unity*|*Budgie*)
      if command -v gsettings >/dev/null 2>&1; then
        v="$(timeout 3 gsettings get org.gnome.settings-daemon.plugins.power sleep-inactive-ac-type 2>/dev/null | tr -d "'")"
        t="$(timeout 3 gsettings get org.gnome.settings-daemon.plugins.power sleep-inactive-ac-timeout 2>/dev/null | awk '{ print $NF }')"
        if [ "$v" = "nothing" ] || [ "$t" = "0" ]; then out="off on mains power (GNOME setting)"
        elif [ -n "$v" ] && [[ "$t" =~ ^[0-9]+$ ]]; then out="$v after $((t / 60)) min without input, on mains power (GNOME setting)"
        fi
      fi ;;
  esac
  if [ -n "$out" ]; then echo "sleep when idle: $out"
  else echo "sleep when idle: not known for this desktop (${XDG_CURRENT_DESKTOP:-no desktop named}); ask the user if the run must outlast their presence"; fi
}
idle_sleep
# Other unattended runs on this machine share the cores, the RAM and the plan's usage limits.
if systemctl --user show-environment >/dev/null 2>&1; then
  others="$(systemctl --user list-units --no-legend --plain 'ua-*.service' 2>/dev/null | awk '{print $1}' |
            { if [ -n "$PREFIX" ]; then grep -v "^$PREFIX-" || true; else cat; fi; })"
  if [ -n "$others" ]; then
    echo "jobs of other unattended runs on this machine (leave them their share):"
    for u in $others; do
      systemctl --user show "$u" -p MemoryCurrent -p MemoryMax -p CPUQuotaPerSecUSec 2>/dev/null | awk -F= -v u="$u" '
        function mb(v) { return (v ~ /^[0-9]+$/) ? sprintf("%.0fM", v / 1048576) : v }
        {a[$1] = $2}
        END { printf "  %-40s mem %s of %s, cpu quota %s\n", u, mb(a["MemoryCurrent"]), mb(a["MemoryMax"]), a["CPUQuotaPerSecUSec"] }'
    done
  fi
fi
reg="${XDG_STATE_HOME:-$HOME/.local/state}/claude-unattended/runs"
if [ -d "$reg" ]; then
  for f in "$reg"/*; do
    [ -f "$f" ] || continue
    [ -n "$PREFIX" ] && [ "$(basename "$f")" = "$PREFIX" ] && continue
    d="$(sed -n 's/^dir=//p' "$f" | head -n 1)"
    [ -n "$d" ] && [ -f "$d/STATE.md" ] || continue
    st="$(grep -m 1 '^STATUS:' "$d/STATE.md" 2>/dev/null | cut -c1-100)"
    case "$st" in "STATUS: DONE"*|"STATUS: STOPPED"*) continue ;; esac
    echo "another unattended run is open: $d  ($st)"
  done
fi
exit 0
