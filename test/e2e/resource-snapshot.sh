#!/usr/bin/env bash
# Snapshot system resources for diagnosing leaks across test files.
# Designed to be cheap (<100ms) and safe to call frequently.
# Output is appended to $SNAPSHOT_LOG (default: test-artifacts/resource-snapshot.log)

set -u

LOG="${SNAPSHOT_LOG:-test-artifacts/resource-snapshot.log}"
LABEL="${1:-unlabeled}"
mkdir -p "$(dirname "$LOG")"

{
  echo "===== $(date -u +%Y-%m-%dT%H:%M:%SZ) label=$LABEL ====="

  echo "--- ulimits (soft) ---"
  ulimit -Sn -Su -Sv 2>/dev/null || ulimit -a

  echo "--- process counts ---"
  ps -eo comm= | sort | uniq -c | sort -rn | head -15

  echo "--- chrome/driver/node FDs ---"
  # Count FDs per relevant process. Use /proc when available.
  for pid in $(pgrep -f 'chrome|chromedriver|geckodriver|node|anvil' 2>/dev/null); do
    if [ -d "/proc/$pid/fd" ]; then
      fds=$(ls "/proc/$pid/fd" 2>/dev/null | wc -l)
      comm=$(cat "/proc/$pid/comm" 2>/dev/null || echo '?')
      printf '  pid=%s fds=%s comm=%s\n' "$pid" "$fds" "$comm"
    fi
  done

  echo "--- system FD usage ---"
  if [ -r /proc/sys/fs/file-nr ]; then
    # allocated, free, max
    cat /proc/sys/fs/file-nr
  fi

  echo "--- zombies ---"
  ps -eo pid,ppid,state,comm | awk '$3=="Z" { print }' || true

  echo "--- /tmp usage ---"
  df -h /tmp 2>/dev/null | tail -1
  # Largest items in /tmp without recursing too deeply
  du -sh /tmp/.org.chromium.* /tmp/scoped_dir* /tmp/playwright* 2>/dev/null | sort -h | tail -10 || true

  echo "--- /dev/shm usage ---"
  df -h /dev/shm 2>/dev/null | tail -1

  echo "--- memory ---"
  free -m 2>/dev/null | head -2

  echo "--- sockets (TIME_WAIT/CLOSE_WAIT counts) ---"
  if command -v ss >/dev/null 2>&1; then
    ss -tan 2>/dev/null | awk 'NR>1 {print $1}' | sort | uniq -c | sort -rn
  fi

  echo
} >> "$LOG" 2>&1
