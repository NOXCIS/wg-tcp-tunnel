#!/bin/bash
# Measure WireGuard handshake time

set -e

INTERFACE_NAME="$1"
TIMEOUT="${2:-30}"

if [ -z "$INTERFACE_NAME" ]; then
    echo "Usage: $0 <interface_name> [timeout]"
    exit 1
fi

# Function to check if handshake occurred
check_handshake() {
    local iface="$1"
    
    # Try wg first (for WireGuard)
    local output=$(wg show "$iface" latest-handshakes 2>/dev/null || echo "")
    if [ -n "$output" ]; then
        # Extract the timestamp
        local timestamp=$(echo "$output" | awk '{print $2}')
        if [ -n "$timestamp" ] && [ "$timestamp" != "0" ]; then
            echo "$timestamp"
            return 0
        fi
    fi
    
    # Try awg for AmneziaWG
    local output=$(awg show "$iface" latest-handshakes 2>/dev/null || echo "")
    if [ -n "$output" ]; then
        local timestamp=$(echo "$output" | awk '{print $2}')
        if [ -n "$timestamp" ] && [ "$timestamp" != "0" ]; then
            echo "$timestamp"
            return 0
        fi
    fi
    
    return 1
}

# Start time
START_TIME=$(date +%s.%N)

# Wait for handshake with timeout
ELAPSED=0
INTERVAL=0.1
HANDSHAKE_TIME=""

while [ $(echo "$ELAPSED < $TIMEOUT" | bc) -eq 1 ]; do
    if HANDSHAKE_TIMESTAMP=$(check_handshake "$INTERFACE_NAME"); then
        # Calculate elapsed time
        END_TIME=$(date +%s.%N)
        ELAPSED_SECONDS=$(echo "$END_TIME - $START_TIME" | bc)
        HANDSHAKE_TIME="$ELAPSED_SECONDS"
        break
    fi
    sleep $INTERVAL
    ELAPSED=$(echo "$ELAPSED + $INTERVAL" | bc)
done

if [ -z "$HANDSHAKE_TIME" ]; then
    echo "TIMEOUT"
    exit 1
else
    echo "$HANDSHAKE_TIME"
    exit 0
fi