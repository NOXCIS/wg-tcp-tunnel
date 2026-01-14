#!/bin/bash
# Get atomic monotonic time for precise measurements
# Uses Python's time.monotonic() which provides nanosecond precision
# and is not affected by system clock adjustments

# Try Python first (most precise, monotonic, atomic)
if command -v python3 >/dev/null 2>&1; then
    python3 /scripts/common/get-atomic-time.py 2>/dev/null && exit 0
fi

# Fallback to /proc/uptime (monotonic, but less precise)
if [ -f /proc/uptime ]; then
    # Read uptime in seconds with microsecond precision
    UPTIME=$(cat /proc/uptime | awk '{print $1}')
    echo "$UPTIME"
    exit 0
fi

# Last resort: date with nanoseconds (not monotonic, but precise)
date +%s.%N
