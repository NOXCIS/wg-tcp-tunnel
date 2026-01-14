#!/bin/bash
# Stress test: Rapidly activate/deactivate interface and measure average handshake time
# Usage: stress-handshake-test.sh <interface_name> <wg|awg> [iterations] [timeout_per_iteration]

# Don't use set -e because we want to continue even if some iterations fail

INTERFACE_NAME="$1"
WG_TYPE="$2"
ITERATIONS="${3:-100}"
TIMEOUT="${4:-30}"

if [ -z "$INTERFACE_NAME" ] || [ -z "$WG_TYPE" ]; then
    echo "Usage: $0 <interface_name> <wg|awg> [iterations] [timeout_per_iteration]"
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

# Function to measure single handshake
measure_single_handshake() {
    local iface="$1"
    local timeout_sec="$2"
    
    # Record start time
    local start_time=$(/scripts/common/get-monotonic-time.sh)
    
    # Wait for handshake
    local elapsed=0
    local interval=0.1
    local handshake_time=""
    
    while [ $(echo "$elapsed < $timeout_sec" | bc) -eq 1 ]; do
        if check_handshake "$iface" >/dev/null 2>&1; then
            local end_time=$(/scripts/common/get-monotonic-time.sh)
            handshake_time=$(echo "$end_time - $start_time" | bc)
            echo "$handshake_time"
            return 0
        fi
        sleep $interval
        elapsed=$(echo "$elapsed + $interval" | bc)
    done
    
    # Timeout
    return 1
}

echo "Starting stress test: ${ITERATIONS} iterations of activate/deactivate"
echo "Interface: ${INTERFACE_NAME}, Type: ${WG_TYPE}"
echo ""

# For AmneziaWG, ensure symlink exists
if [ "$WG_TYPE" = "awg" ]; then
    mkdir -p /etc/amnezia/amneziawg
    if [ ! -L "/etc/amnezia/amneziawg/${INTERFACE_NAME}.conf" ]; then
        ln -sf "/etc/wireguard/${INTERFACE_NAME}.conf" "/etc/amnezia/amneziawg/${INTERFACE_NAME}.conf"
    fi
fi

# Arrays to store results
declare -a handshake_times=()
declare -a successful_iterations=()
declare -a failed_iterations=()

# Run stress test
for i in $(seq 1 $ITERATIONS); do
    # Bring down interface first (in case it's already up)
    $WG_CMD down "$INTERFACE_NAME" >/dev/null 2>&1 || true
    sleep 0.1  # Brief pause between down/up
    
    # Bring up interface
    $WG_CMD up "$INTERFACE_NAME" >/dev/null 2>&1 || {
        echo "Iteration $i: Failed to start interface" >&2
        failed_iterations+=($i)
        continue
    }
    
    # Measure handshake time
    if handshake_time=$(measure_single_handshake "$INTERFACE_NAME" "$TIMEOUT" 2>/dev/null); then
        handshake_times+=($handshake_time)
        successful_iterations+=($i)
        if [ $((i % 10)) -eq 0 ]; then
            echo "Progress: $i/$ITERATIONS iterations completed"
        fi
    else
        echo "Iteration $i: Handshake timeout" >&2
        failed_iterations+=($i)
    fi
    
    # Bring down interface
    $WG_CMD down "$INTERFACE_NAME" >/dev/null 2>&1 || true
    sleep 0.1  # Brief pause before next iteration
done

# Calculate statistics
SUCCESS_COUNT=${#successful_iterations[@]}
FAIL_COUNT=${#failed_iterations[@]}

if [ $SUCCESS_COUNT -eq 0 ]; then
    echo "STRESS_TEST_RESULTS"
    echo "AVERAGE_HANDSHAKE_TIME=N/A"
    echo "MIN_HANDSHAKE_TIME=N/A"
    echo "MAX_HANDSHAKE_TIME=N/A"
    echo "SUCCESS_COUNT=0"
    echo "FAIL_COUNT=$FAIL_COUNT"
    echo "STATUS=Failed"
    exit 1
fi

# Calculate average, min, max
TOTAL=0
MIN=${handshake_times[0]}
MAX=${handshake_times[0]}

for time in "${handshake_times[@]}"; do
    TOTAL=$(echo "$TOTAL + $time" | bc)
    if (( $(echo "$time < $MIN" | bc -l) )); then
        MIN=$time
    fi
    if (( $(echo "$time > $MAX" | bc -l) )); then
        MAX=$time
    fi
done

AVERAGE=$(echo "scale=6; $TOTAL / $SUCCESS_COUNT" | bc)

# Output results
echo ""
echo "=== Stress Test Results ==="
echo "Total iterations: $ITERATIONS"
echo "Successful: $SUCCESS_COUNT"
echo "Failed: $FAIL_COUNT"
echo "Average handshake time: ${AVERAGE}s"
echo "Min handshake time: ${MIN}s"
echo "Max handshake time: ${MAX}s"
echo ""

# Output in parseable format
echo "STRESS_TEST_RESULTS"
echo "AVERAGE_HANDSHAKE_TIME=$AVERAGE"
echo "MIN_HANDSHAKE_TIME=$MIN"
echo "MAX_HANDSHAKE_TIME=$MAX"
echo "SUCCESS_COUNT=$SUCCESS_COUNT"
echo "FAIL_COUNT=$FAIL_COUNT"
echo "STATUS=Success"
