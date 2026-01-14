#!/bin/bash
# Start WireGuard/AmneziaWG interface and measure handshake time from start

set -e

INTERFACE_NAME="$1"
WG_TYPE="$2"  # wg or awg
TIMEOUT="${3:-30}"

if [ -z "$INTERFACE_NAME" ] || [ -z "$WG_TYPE" ]; then
    echo "Usage: $0 <interface_name> <wg|awg> [timeout]"
    exit 1
fi

# Determine the command to use
if [ "$WG_TYPE" = "awg" ]; then
    WG_CMD="awg-quick"
    WG_SHOW_CMD="awg"
else
    WG_CMD="wg-quick"
    WG_SHOW_CMD="wg"
fi

# Function to check if handshake occurred
check_handshake() {
    local iface="$1"
    # Use timeout to prevent awg/wg show from hanging (1 second max per check)
    local output=$(timeout 1 $WG_SHOW_CMD show "$iface" latest-handshakes 2>/dev/null || echo "")
    if [ -n "$output" ]; then
        local timestamp=$(echo "$output" | awk '{print $2}')
        if [ -n "$timestamp" ] && [ "$timestamp" != "0" ]; then
            echo "$timestamp"
            return 0
        fi
    fi
    return 1
}

# Record start time BEFORE starting the interface using atomic monotonic time
START_TIME=$(/scripts/common/get-monotonic-time.sh)

# Start the interface
echo "Starting ${WG_TYPE} interface ${INTERFACE_NAME} at ${START_TIME}..."

# For AmneziaWG, ensure symlink exists
if [ "$WG_TYPE" = "awg" ]; then
    mkdir -p /etc/amnezia/amneziawg
    if [ ! -L "/etc/amnezia/amneziawg/${INTERFACE_NAME}.conf" ]; then
        ln -sf "/etc/wireguard/${INTERFACE_NAME}.conf" "/etc/amnezia/amneziawg/${INTERFACE_NAME}.conf"
    fi
fi

# Start the interface - this is the moment we start measuring from
# Suppress verbose output from wg-quick/awg-quick
$WG_CMD up "$INTERFACE_NAME" >/dev/null 2>&1 || {
    echo "Failed to start ${INTERFACE_NAME}"
    exit 1
}

echo "Interface ${INTERFACE_NAME} started, waiting for handshake..."

# Wait for handshake with timeout
ELAPSED=0
INTERVAL=0.1
HANDSHAKE_TIME=""

while [ $(echo "$ELAPSED < $TIMEOUT" | bc) -eq 1 ]; do
    if HANDSHAKE_TIMESTAMP=$(check_handshake "$INTERFACE_NAME"); then
        # Calculate elapsed time using atomic monotonic time
        END_TIME=$(/scripts/common/get-monotonic-time.sh)
        ELAPSED_SECONDS=$(echo "$END_TIME - $START_TIME" | bc)
        HANDSHAKE_TIME="$ELAPSED_SECONDS"
        echo "Handshake detected at ${END_TIME}, elapsed: ${ELAPSED_SECONDS}s"
        # Output the handshake time as the final line (for easy extraction)
        echo "$HANDSHAKE_TIME"
        exit 0
    fi
    sleep $INTERVAL
    ELAPSED=$(echo "$ELAPSED + $INTERVAL" | bc)
done

if [ -z "$HANDSHAKE_TIME" ]; then
    echo "TIMEOUT"
    exit 1
fi
