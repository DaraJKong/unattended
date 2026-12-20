#!/usr/bin/env bash
# Show this run's detached jobs: units that are running or recently stopped (with memory use), for each running
# one the last line of its log and how old that line is, and every done flag in JOBS_DIR. Capped commands
# (capped.sh with UNIT_PREFIX, as the run folder's run.sh starts them) are listed while they run: one left behind
# by a stopped session or helper shows up here.
# Run it when resuming, before launching anything, so nothing is started twice; and read the log lines: a job can
# be alive and far behind its schedule.
# Usage: jobs.sh          (JOBS_DIR and UNIT_PREFIX as for detached.sh)
PREFIX="${UNIT_PREFIX:-ua}"
JOBS="${JOBS_DIR:-.unattended/jobs}"
age() {
  if [ "$1" -lt 120 ]; then echo "$1 s"
  elif [ "$1" -lt 7200 ]; then echo "$(( $1 / 60 )) min"
  else echo "$(( $1 / 3600 )) h $(( $1 % 3600 / 60 )) min"; fi
}
if ! systemctl --user show-environment >/dev/null 2>&1; then
  echo "units ($PREFIX-*): systemd user services are not available here, so only the done flags can be shown"
  units=""
else
  units=$(systemctl --user list-units --all --no-legend --plain "$PREFIX-*.service" 2>/dev/null | awk '{print $1}')
  echo "units ($PREFIX-*):"
  if [ -z "$units" ]; then echo "  none running"; fi
fi
now=$(date +%s)
for u in $units; do
  props="$(systemctl --user show "$u" -p ActiveState -p SubState -p MemoryCurrent -p MemoryPeak -p MemoryMax \
           -p ActiveEnterTimestamp 2>/dev/null)"
  printf '%s\n' "$props" | awk -F= -v u="$u" '
      function mb(v) { return (v ~ /^[0-9]+$/) ? sprintf("%.0fM", v / 1048576) : v }
      {a[$1] = $2}
      END { peak = (a["MemoryPeak"] ~ /^[0-9]+$/) ? " (peak " mb(a["MemoryPeak"]) ")" : ""
            printf "  %-34s %s/%s  mem %s of %s%s  since %s\n", u, a["ActiveState"], a["SubState"],
            mb(a["MemoryCurrent"]), mb(a["MemoryMax"]), peak, a["ActiveEnterTimestamp"] }'
  case "$props" in
    *ActiveState=active*|*ActiveState=activating*|*ActiveState=deactivating*)
      name="${u#"$PREFIX-"}"; name="${name%.service}"; log="$JOBS/$name.log"
      if [ -s "$log" ]; then
        last="$(tail -c 4000 "$log" | tr '\r' '\n' | awk 'NF { l = $0 } END { print l }' | cut -c1-200)"
        printf '      last log line, %s ago: %s\n' "$(age $(( now - $(stat -c %Y "$log") )))" "$last"
      elif [ -e "$log" ]; then
        printf '      the log is empty, %s after the launch\n' "$(age $(( now - $(stat -c %Y "$log") )))"
      fi ;;
  esac
done
scopes=$(systemctl --user list-units --no-legend --plain "$PREFIX-capped-*.scope" 2>/dev/null | awk '{print $1}')
if [ -n "$scopes" ]; then
  echo "capped commands running now ($PREFIX-capped-*):"
  for u in $scopes; do
    props="$(systemctl --user show "$u" -p MemoryCurrent -p MemoryMax -p ActiveEnterTimestamp -p ControlGroup 2>/dev/null)"
    printf '%s\n' "$props" | awk -F= -v u="$u" '
        function mb(v) { return (v ~ /^[0-9]+$/) ? sprintf("%.0fM", v / 1048576) : v }
        {a[$1] = $2}
        END { printf "  %-34s mem %s of %s  since %s\n", u, mb(a["MemoryCurrent"]), mb(a["MemoryMax"]), a["ActiveEnterTimestamp"] }'
    cg="$(printf '%s\n' "$props" | sed -n 's/^ControlGroup=//p')"
    pid="$(head -n 1 "/sys/fs/cgroup$cg/cgroup.procs" 2>/dev/null || true)"
    [ -n "$pid" ] && printf '      %s\n' "$(ps -o args= -p "$pid" 2>/dev/null | cut -c1-160)"
  done
fi
echo "done flags in $JOBS:"
found=0
for f in "$JOBS"/*.done; do
  [ -e "$f" ] || continue
  found=1
  printf '  %-24s %s\n' "$(basename "$f" .done)" "$(cat "$f")"
done
[ "$found" = 0 ] && echo "  none"
echo "(how each job was launched: $JOBS/<name>.cmd)"
exit 0
