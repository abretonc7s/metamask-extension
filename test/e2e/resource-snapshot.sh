#!/usr/bin/env bash
# Instrumented + hardened resource snapshot.
# Each section has a timeout so nothing can hang the test run.

set -u

LOG="${SNAPSHOT_LOG:-test-artifacts/resource-snapshot.log}"
LABEL="${1:-unlabeled}"
mkdir -p "$(dirname "$LOG")"

# Run a command with a timeout and a section header. Never fails.
section() {
  local name="$1"; shift
  local start_ns end_ns
  start_ns=$(date +%s%N)
  echo "--- $name ---"
  timeout --foreground --kill-after=1s 3s "$@" 2>&1 || echo "[section '$name' timed out or errored: $?]"
  end_ns=$(date +%s%N)
  echo "[took $(( (end_ns - start_ns) / 1000000 ))ms]"
}

{
  echo "===== $(date -u +%Y-%m-%dT%H:%M:%SZ) label=$LABEL pid=$$ ====="

  section "ulimits" bash -c 'ulimit -Sn; ulimit -Su; ulimit -Sv'

  section "process counts" bash -c "ps -eo comm= | sort | uniq -c | sort -rn | head -15"

  section "system FD usage" bash -c '[ -r /proc/sys/fs/file-nr ] && cat /proc/sys/fs/file-nr || echo "n/a"'

  section "memory" bash -c "free -m | head -2"

  section "/dev/shm" bash -c "df -h /dev/shm | tail -1"

  section "/tmp df" bash -c "df -h /tmp | tail -1"

  # Skip `du` entirely — it's the most likely hanger. Use find with a depth limit instead.
  section "/tmp top entries" bash -c "ls -la /tmp 2>/dev/null | head -20"

  section "zombies" bash -c "ps -eo pid,ppid,state,comm | awk '\$3==\"Z\"'"

  section "sockets" bash -c "ss -tan 2>/dev/null | awk 'NR>1 {print \$1}' | sort | uniq -c | sort -rn | head -10"

  # FD-per-process loop with explicit timeout per pid
  echo "--- chrome/driver FDs ---"
  start_ns=$(date +%s%N)
  pids=$(pgrep -f 'chromedriver|chrome|geckodriver|anvil' 2>/dev/null | head -30 || true)
  for pid in $pids; do
    if [ -d "/proc/$pid/fd" ]; then
      fds=$(timeout 1s bash -c "ls /proc/$pid/fd 2>/dev/null | wc -l" || echo "?")
      comm=$(timeout 1s cat "/proc/$pid/comm" 2>/dev/null || echo '?')
      printf '  pid=%s fds=%s comm=%s\n' "$pid" "$fds" "$comm"
    fi
  done
  end_ns=$(date +%s%N)
  echo "[took $(( (end_ns - start_ns) / 1000000 ))ms]"

  echo
} 2>&1 | tee -a "$LOG"

# Print a compact one-liner to stderr so it's visible in CI even if stdout is buffered
procs=$(ps -eo comm= 2>/dev/null | wc -l)
zombies=$(ps -eo state= 2>/dev/null | awk '$1=="Z"{n++} END{print n+0}')
chrome=$(pgrep -c -f 'chrome' 2>/dev/null || echo 0)
crashpad=$(pgrep -c -f 'chrome_crashpad' 2>/dev/null || echo 0)
mem_avail=$(awk '/MemAvailable/{print int($2/1024)"M"}' /proc/meminfo 2>/dev/null || echo '?')
echo "[resource-snapshot] $LABEL | procs=$procs zombies=$zombies chrome=$chrome crashpad=$crashpad mem_avail=$mem_avail" >&2
