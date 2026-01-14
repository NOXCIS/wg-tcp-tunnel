#!/bin/bash
# Comprehensive test runner that orchestrates the entire test

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOCKER_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_ROOT="$(cd "$DOCKER_DIR/.." && pwd)"
RESULTS_DIR="${DOCKER_DIR}/RESULTS"
DOCKER_COMPOSE_FILE="${DOCKER_DIR}/docker-compose.yml"

# Test duration multiplier (default: 1.0 = no change)
# Set TEST_DURATION_MULTIPLIER environment variable to scale all test durations
# Example: TEST_DURATION_MULTIPLIER=2.0 will double all test durations
TEST_DURATION_MULTIPLIER="${TEST_DURATION_MULTIPLIER:-1.0}"

# Base durations (in seconds)
BASE_HANDSHAKE_DURATION=30
BASE_STRESS_ITERATIONS=100
BASE_STRESS_TIMEOUT=30
BASE_PING_DURATION=60
BASE_BANDWIDTH_DURATION=10

# Calculate actual durations with multiplier
HANDSHAKE_DURATION=$(echo "$BASE_HANDSHAKE_DURATION * $TEST_DURATION_MULTIPLIER" | bc | cut -d. -f1)
STRESS_ITERATIONS=$(echo "$BASE_STRESS_ITERATIONS * $TEST_DURATION_MULTIPLIER" | bc | cut -d. -f1)
STRESS_TIMEOUT=$(echo "$BASE_STRESS_TIMEOUT * $TEST_DURATION_MULTIPLIER" | bc | cut -d. -f1)
PING_DURATION=$(echo "$BASE_PING_DURATION * $TEST_DURATION_MULTIPLIER" | bc | cut -d. -f1)
BANDWIDTH_DURATION=$(echo "$BASE_BANDWIDTH_DURATION * $TEST_DURATION_MULTIPLIER" | bc | cut -d. -f1)

# Calculate timeout buffers (add 5-15 seconds buffer to actual durations)
HANDSHAKE_TIMEOUT=$(echo "$HANDSHAKE_DURATION + 5" | bc | cut -d. -f1)
PING_TIMEOUT=$(echo "$PING_DURATION + 15" | bc | cut -d. -f1)
BANDWIDTH_TIMEOUT=$(echo "$BANDWIDTH_DURATION + 50" | bc | cut -d. -f1)
STRESS_TIMEOUT_TOTAL=$(echo "$STRESS_ITERATIONS * 1.5" | bc | cut -d. -f1)

mkdir -p "$RESULTS_DIR"

RESULTS_FILE="${RESULTS_DIR}/test-results-$(date +%Y%m%d-%H%M%S).md"

echo "=== WireGuard TCP Tunnel Handshake Performance Test ==="
echo "Results will be saved to: $RESULTS_FILE"
if [ "$TEST_DURATION_MULTIPLIER" != "1.0" ]; then
    echo "Test Duration Multiplier: ${TEST_DURATION_MULTIPLIER}x"
    echo "  Handshake test: ${HANDSHAKE_DURATION}s (base: ${BASE_HANDSHAKE_DURATION}s)"
    echo "  Stress test: ${STRESS_ITERATIONS} iterations (base: ${BASE_STRESS_ITERATIONS})"
    echo "  Ping test: ${PING_DURATION}s (base: ${BASE_PING_DURATION}s)"
    echo "  Bandwidth test: ${BANDWIDTH_DURATION}s (base: ${BASE_BANDWIDTH_DURATION}s)"
fi
echo ""

# Initialize results file
cat > "$RESULTS_FILE" <<EOF
# WireGuard TCP Tunnel Handshake Performance Test Results

**Test Date:** $(date)

## Test Configuration

- **Server:** 1 container with 3 WireGuard + 3 AmneziaWG interfaces
- **Clients:** 4 containers (one per test scenario)
- **Test Duration Multiplier:** ${TEST_DURATION_MULTIPLIER}x
- **Handshake Test Duration:** ${HANDSHAKE_DURATION} seconds per scenario
- **Stress Handshake Test:** ${STRESS_ITERATIONS} rapid activate/deactivate cycles per scenario
- **Ping Test:** Ping google.com for ${PING_DURATION} seconds per scenario
- **Bandwidth Test:** Real internet connectivity test using speedtest-cli through the tunnel (${BANDWIDTH_DURATION}s)

## Test Scenarios

1. **WireGuard without TCP Tunneling** - Direct UDP connection
2. **WireGuard with TCP Tunneling** - UDP wrapped in TCP
3. **AmneziaWG without TCP Tunneling** - Direct UDP connection
4. **AmneziaWG with TCP Tunneling** - UDP wrapped in TCP

---

## Results

| Test Scenario | Handshake Time (seconds) | Status | Notes |
|---------------|--------------------------|--------|-------|
EOF

# Start docker-compose
echo "Starting Docker containers..."
cd "$DOCKER_DIR"
docker-compose up -d --build

echo "Waiting for containers to be ready..."
sleep 10

# Test scenarios with their configurations
# Format: client_type:interface:client_ip:server_ip
declare -a SCENARIOS=(
    "wg-no-tunnel:wg1:10.1.0.2:10.1.0.1"
    "wg-tunnel:wg2:10.2.0.2:10.2.0.1"
    "awg-no-tunnel:awg1:10.4.0.2:10.4.0.1"
    "awg-tunnel:awg2:10.5.0.2:10.5.0.1"
)

for scenario in "${SCENARIOS[@]}"; do
    IFS=':' read -r client_type interface client_ip server_ip <<< "$scenario"
    CONTAINER_NAME="client-${client_type}"
    
    # Determine WireGuard type
    if [[ "$client_type" == *"awg"* ]]; then
        WG_TYPE="awg"
    else
        WG_TYPE="wg"
    fi
    
    echo ""
    echo "Testing: $client_type (interface: $interface)..."
    
    # First, bring down the interface if it's already up (to ensure clean start)
    docker exec "$CONTAINER_NAME" sh -c "$([ "$WG_TYPE" = "awg" ] && echo "awg-quick" || echo "wg-quick") down $interface >/dev/null 2>&1 || true" 2>/dev/null
    sleep 1
    
    # For tunnel scenarios, ensure TCP tunnel is running and ready
    if [[ "$client_type" == *"tunnel"* ]]; then
        echo "Checking TCP tunnel readiness..."
        
        # First, ensure the process is running
        MAX_WAIT=10
        ELAPSED=0
        while ! docker exec "$CONTAINER_NAME" ps aux 2>/dev/null | grep -q "[w]g-tcp-tunnel"; do
            if [ $ELAPSED -ge $MAX_WAIT ]; then
                echo "Warning: TCP tunnel process not found after ${MAX_WAIT}s, proceeding anyway..."
                break
            fi
            sleep 1
            ELAPSED=$((ELAPSED + 1))
        done
        
        # Wait for TCP tunnel to establish connection to server
        # The TCP tunnel needs time to connect to the server before WireGuard can use it
        # For AmneziaWG, this seems to take longer, so we wait a bit more
        if [[ "$client_type" == *"awg"* ]]; then
            WAIT_TIME=3
            echo "Waiting ${WAIT_TIME}s for AmneziaWG TCP tunnel to establish connection..."
        else
            WAIT_TIME=2
            echo "Waiting ${WAIT_TIME}s for WireGuard TCP tunnel to establish connection..."
        fi
        
        sleep $WAIT_TIME
        
        # Verify the process is still running (if it crashed, we'd know)
        if ! docker exec "$CONTAINER_NAME" ps aux 2>/dev/null | grep -q "[w]g-tcp-tunnel"; then
            echo "Warning: TCP tunnel process not running, but proceeding with test..."
        else
            echo "TCP tunnel appears ready"
        fi
    fi
    
    # Start interface and measure handshake time from the moment wg-quick/awg-quick is executed
    # Capture output and filter to only show essential lines
    # Use timeout to prevent docker exec from hanging
    RAW_OUTPUT=$(timeout $HANDSHAKE_TIMEOUT docker exec "$CONTAINER_NAME" /scripts/common/start-and-measure-handshake.sh "$interface" "$WG_TYPE" $HANDSHAKE_DURATION 2>&1 || {
        EXIT_CODE=$?
        if [ $EXIT_CODE -eq 124 ]; then
            echo "TIMEOUT: docker exec command timed out after ${HANDSHAKE_TIMEOUT} seconds"
            echo "TIMEOUT"
        else
            echo "ERROR: docker exec failed with exit code $EXIT_CODE"
            echo "TIMEOUT"
        fi
    })
    
    # Extract handshake time - the script outputs it as the last line
    # First try to get the last line that's just a number
    HANDSHAKE_TIME=$(echo "$RAW_OUTPUT" | grep -E "^[0-9]+\.[0-9]+$" | tail -1)
    
    # If not found, extract from "elapsed: Xs" pattern (fallback)
    if [ -z "$HANDSHAKE_TIME" ]; then
        HANDSHAKE_TIME=$(echo "$RAW_OUTPUT" | grep "elapsed:" | sed -E 's/.*elapsed: ([0-9]+\.[0-9]+)s.*/\1/' | tail -1)
    fi
    
    # Check for timeout
    if [ -z "$HANDSHAKE_TIME" ] || echo "$RAW_OUTPUT" | grep -q "TIMEOUT"; then
        HANDSHAKE_TIME="N/A"
        STATUS="❌ Timeout"
        NOTES="Handshake did not occur within ${HANDSHAKE_DURATION} seconds"
    else
        STATUS="✅ Success"
        NOTES="Handshake completed successfully"
    fi
    
    # Format scenario name for display
    SCENARIO_NAME=$(echo "$client_type" | sed 's/-/ /g' | awk '{for(i=1;i<=NF;i++)sub(/./,toupper(substr($i,1,1)),$i)}1')
    
    # Display only essential output lines (filter out verbose wg-quick output)
    echo "$RAW_OUTPUT" | grep -E "(Starting|Interface.*started|Handshake detected)" || true
    echo "${HANDSHAKE_TIME} seconds - $STATUS"
    
    # Append to results file
    echo "| $SCENARIO_NAME | ${HANDSHAKE_TIME} | $STATUS | $NOTES |" >> "$RESULTS_FILE"
done

# Wait for stabilization before stress tests
echo ""
echo "Regular handshake tests completed. Waiting 2 seconds before stress tests..."
sleep 2

# Run stress handshake tests (rapid activate/deactivate 100 times)
echo ""
echo "=== Starting Stress Handshake Tests ==="
echo "Rapidly activating/deactivating interface 100 times per scenario..."
echo ""

for scenario in "${SCENARIOS[@]}"; do
    IFS=':' read -r client_type interface client_ip server_ip <<< "$scenario"
    CONTAINER_NAME="client-${client_type}"
    
    # Determine WireGuard type
    if [[ "$client_type" == *"awg"* ]]; then
        WG_TYPE="awg"
    else
        WG_TYPE="wg"
    fi
    
    SCENARIO_NAME=$(echo "$client_type" | sed 's/-/ /g' | awk '{for(i=1;i<=NF;i++)sub(/./,toupper(substr($i,1,1)),$i)}1')
    
    echo "Running stress test for $SCENARIO_NAME..."
    
    # Run stress test with timeout
    RAW_OUTPUT=$(timeout $STRESS_TIMEOUT_TOTAL docker exec "$CONTAINER_NAME" /scripts/common/stress-handshake-test.sh "$interface" "$WG_TYPE" $STRESS_ITERATIONS $STRESS_TIMEOUT 2>&1 || {
        EXIT_CODE=$?
        if [ $EXIT_CODE -eq 124 ]; then
            echo "TIMEOUT: Stress test timed out after ${STRESS_TIMEOUT_TOTAL} seconds"
        else
            echo "ERROR: Stress test failed with exit code $EXIT_CODE"
        fi
    })
    
    # Parse stress test results
    if echo "$RAW_OUTPUT" | grep -q "STRESS_TEST_RESULTS"; then
        AVG_TIME=$(echo "$RAW_OUTPUT" | grep "^AVERAGE_HANDSHAKE_TIME=" | cut -d'=' -f2)
        MIN_TIME=$(echo "$RAW_OUTPUT" | grep "^MIN_HANDSHAKE_TIME=" | cut -d'=' -f2)
        MAX_TIME=$(echo "$RAW_OUTPUT" | grep "^MAX_HANDSHAKE_TIME=" | cut -d'=' -f2)
        SUCCESS_COUNT=$(echo "$RAW_OUTPUT" | grep "^SUCCESS_COUNT=" | cut -d'=' -f2)
        FAIL_COUNT=$(echo "$RAW_OUTPUT" | grep "^FAIL_COUNT=" | cut -d'=' -f2)
        STRESS_STATUS=$(echo "$RAW_OUTPUT" | grep "^STATUS=" | cut -d'=' -f2)
        
        if [ "$STRESS_STATUS" = "Success" ]; then
            STRESS_DISPLAY_STATUS="✅ Success"
            STRESS_NOTES="Average over ${SUCCESS_COUNT} successful iterations (${FAIL_COUNT} failed) out of ${STRESS_ITERATIONS} total"
        else
            STRESS_DISPLAY_STATUS="❌ Failed"
            STRESS_NOTES="All iterations failed"
            AVG_TIME="N/A"
            MIN_TIME="N/A"
            MAX_TIME="N/A"
        fi
        
        echo "  Average: ${AVG_TIME}s (Min: ${MIN_TIME}s, Max: ${MAX_TIME}s)"
        echo "  Success: ${SUCCESS_COUNT}/${STRESS_ITERATIONS}, Failed: ${FAIL_COUNT}/${STRESS_ITERATIONS}"
    else
        STRESS_DISPLAY_STATUS="❌ Failed"
        AVG_TIME="N/A"
        MIN_TIME="N/A"
        MAX_TIME="N/A"
        SUCCESS_COUNT="0"
        FAIL_COUNT="100"
        STRESS_NOTES="Stress test script failed"
        echo "  ERROR: Could not parse stress test results"
    fi
    
    # Store stress test results (will be added to results file later)
    echo "$SCENARIO_NAME|$AVG_TIME|$MIN_TIME|$MAX_TIME|$SUCCESS_COUNT|$FAIL_COUNT|$STRESS_DISPLAY_STATUS|$STRESS_NOTES" >> "${RESULTS_FILE}.stress"
done

# Add stress test results section to results file
if [ -f "${RESULTS_FILE}.stress" ]; then
    cat >> "$RESULTS_FILE" <<EOF

---

## Stress Handshake Test Results (${STRESS_ITERATIONS} rapid activate/deactivate cycles)

| Test Scenario | Avg Handshake Time (s) | Min (s) | Max (s) | Success | Failed | Status | Notes |
|---------------|------------------------|---------|---------|---------|--------|--------|-------|
EOF
    
    # Append stress test results
    while IFS='|' read -r scenario_name avg_time min_time max_time success_count fail_count status notes; do
        echo "| $scenario_name | $avg_time | $min_time | $max_time | $success_count | $fail_count | $status | $notes |" >> "$RESULTS_FILE"
    done < "${RESULTS_FILE}.stress"
    
    rm -f "${RESULTS_FILE}.stress"
else
    cat >> "$RESULTS_FILE" <<EOF

---

## Stress Handshake Test Results (${STRESS_ITERATIONS} rapid activate/deactivate cycles)

*No stress test results available*

EOF
fi

# Wait for stabilization before starting ping tests
echo ""
echo "Stress handshake tests completed. Waiting 3 seconds for system stabilization..."
sleep 3

# Now run all ping tests concurrently
echo ""
echo "=== Starting Concurrent Ping Tests ==="
echo "Running 4 ping tests concurrently (${PING_DURATION} seconds each)..."
echo ""

# Create temporary directory for ping test outputs
PING_TEMP_DIR=$(mktemp -d)
trap "rm -rf $PING_TEMP_DIR" EXIT

# Array to store ping test PIDs
declare -a PING_PIDS=()
declare -a PING_SCENARIOS=()

# Start all ping tests in background
for scenario in "${SCENARIOS[@]}"; do
    IFS=':' read -r client_type interface client_ip server_ip <<< "$scenario"
    CONTAINER_NAME="client-${client_type}"
    SCENARIO_NAME=$(echo "$client_type" | sed 's/-/ /g' | awk '{for(i=1;i<=NF;i++)sub(/./,toupper(substr($i,1,1)),$i)}1')
    
    # Create temp file for this ping test's output
    PING_OUTPUT_FILE="${PING_TEMP_DIR}/${client_type}.ping"
    
    echo "Starting ping test for $SCENARIO_NAME (pinging google.com for ${PING_DURATION} seconds)..."
    
    # Run ping test in background and capture output
    # Use timeout to prevent docker exec from hanging
    # Simple ping test to google.com to verify tunnel connectivity
    (
        timeout $PING_TIMEOUT docker exec "$CONTAINER_NAME" /scripts/common/send-ping-test.py $PING_DURATION > "$PING_OUTPUT_FILE" 2>&1
        EXIT_CODE=$?
        echo $EXIT_CODE > "${PING_OUTPUT_FILE}.exit"
        if [ $EXIT_CODE -eq 124 ]; then
            echo "TIMEOUT: docker exec timed out after ${PING_TIMEOUT} seconds" >> "$PING_OUTPUT_FILE"
        fi
    ) &
    
    PING_PID=$!
    PING_PIDS+=($PING_PID)
    PING_SCENARIOS+=("$client_type|$SCENARIO_NAME|$PING_OUTPUT_FILE")
done

echo ""
echo "All ping tests started. Waiting for completion (${PING_DURATION} seconds)..."
echo ""

# Wait for all ping tests to complete with progress indicator
START_WAIT=$(date +%s)
for i in "${!PING_PIDS[@]}"; do
    pid="${PING_PIDS[$i]}"
    scenario_info="${PING_SCENARIOS[$i]}"
    IFS='|' read -r client_type scenario_name ping_output_file <<< "$scenario_info"
    
    # Wait for this process with timeout
    ELAPSED=0
    while kill -0 "$pid" 2>/dev/null; do
        sleep 5
        ELAPSED=$(($(date +%s) - $START_WAIT))
        if [ $ELAPSED -ge $PING_TIMEOUT ]; then
            echo "WARNING: Ping test for $scenario_name timed out after ${PING_TIMEOUT} seconds, killing process..."
            kill -TERM "$pid" 2>/dev/null || true
            sleep 2
            kill -KILL "$pid" 2>/dev/null || true
            break
        fi
        # Show progress every 15 seconds
        if [ $((ELAPSED % 15)) -eq 0 ] && [ $ELAPSED -gt 0 ]; then
            echo "  Progress: ${ELAPSED}s / ${PING_DURATION}s elapsed..."
        fi
    done
    
    # Wait for the process to finish (should be immediate if already done)
    wait "$pid" 2>/dev/null || true
done

echo "All ping tests completed. Collecting results..."
echo ""

# Parse all ping test results
PING_RESULTS_TMP="${RESULTS_FILE}.ping"
rm -f "$PING_RESULTS_TMP"
PING_ANALYSIS_TMP="${RESULTS_FILE}.ping_analysis"

# Initialize analysis variables
BEST_PING_RATE=""
WORST_PING_RATE=""

for ping_info in "${PING_SCENARIOS[@]}"; do
    IFS='|' read -r client_type scenario_name ping_output_file <<< "$ping_info"
    CONTAINER_NAME="client-${client_type}"
    
    # Read ping test output
    if [ -f "$ping_output_file" ]; then
        PING_OUTPUT=$(cat "$ping_output_file")
        EXIT_CODE=$(cat "${ping_output_file}.exit" 2>/dev/null || echo "1")
    else
        PING_OUTPUT="PING_TEST_FAILED"
        EXIT_CODE="1"
    fi
    
    # Parse ping test results
    if echo "$PING_OUTPUT" | grep -q "PING_TEST_RESULTS"; then
        PING_TRANSMITTED=$(echo "$PING_OUTPUT" | grep "^TRANSMITTED=" | cut -d'=' -f2)
        PING_RECEIVED=$(echo "$PING_OUTPUT" | grep "^RECEIVED=" | cut -d'=' -f2)
        PING_PACKET_LOSS=$(echo "$PING_OUTPUT" | grep "^PACKET_LOSS=" | cut -d'=' -f2)
        PING_SUCCESS_RATE=$(echo "$PING_OUTPUT" | grep "^SUCCESS_RATE=" | cut -d'=' -f2)
        PING_MIN_RTT=$(echo "$PING_OUTPUT" | grep "^MIN_RTT=" | cut -d'=' -f2)
        PING_AVG_RTT=$(echo "$PING_OUTPUT" | grep "^AVG_RTT=" | cut -d'=' -f2)
        PING_MAX_RTT=$(echo "$PING_OUTPUT" | grep "^MAX_RTT=" | cut -d'=' -f2)
        
        # Determine ping test status
        if [ -n "$PING_RECEIVED" ] && [ "$PING_RECEIVED" != "0" ]; then
            PING_STATUS="✅ Success"
            # Check if we got reasonable number of pings
            if [ -n "$PING_TRANSMITTED" ] && [ "$PING_TRANSMITTED" != "0" ]; then
                EXPECTED_PINGS=$(echo "$PING_DURATION * 1" | bc | cut -d. -f1)  # ~1 ping per second
                PING_COUNT_RATIO=$(echo "scale=2; $PING_TRANSMITTED / $EXPECTED_PINGS" | bc)
                if (( $(echo "$PING_COUNT_RATIO >= 0.9" | bc -l) )); then
                    PING_NOTES="Test completed successfully"
                else
                    PING_NOTES="Only ${PING_TRANSMITTED} pings sent (expected: ~${EXPECTED_PINGS})"
                fi
            else
                PING_NOTES="Test completed"
            fi
        else
            PING_STATUS="❌ Failed"
            PING_NOTES="No pings received"
            PING_TRANSMITTED="0"
            PING_RECEIVED="0"
            PING_SUCCESS_RATE="0.00"
            PING_MIN_RTT="N/A"
            PING_AVG_RTT="N/A"
            PING_MAX_RTT="N/A"
            PING_PACKET_LOSS="100.00"
        fi
        
        # Display ping test summary
        echo "=== $scenario_name Ping Test Results ==="
        echo "$PING_OUTPUT" | grep -A 10 "=== Ping Test Results ===" || true
        echo ""
    else
        PING_STATUS="❌ Failed"
        PING_NOTES="Ping test script failed"
        PING_TRANSMITTED="0"
        PING_RECEIVED="0"
        PING_SUCCESS_RATE="0.00"
        PING_MIN_RTT="N/A"
        PING_AVG_RTT="N/A"
        PING_MAX_RTT="N/A"
        PING_PACKET_LOSS="100.00"
        echo "ERROR: Ping test failed for $scenario_name"
        echo "$PING_OUTPUT" | head -20
        echo ""
    fi
    
    # Store ping results
    echo "$scenario_name|$PING_TRANSMITTED|$PING_RECEIVED|${PING_SUCCESS_RATE}%|${PING_MIN_RTT}|${PING_AVG_RTT}|${PING_MAX_RTT}|$PING_STATUS|$PING_NOTES" >> "$PING_RESULTS_TMP"
    
    # Calculate ping test analysis
    RATE_NUM=$(echo "$PING_SUCCESS_RATE" | sed 's/%//' | xargs)
    if [ -n "$RATE_NUM" ] && [ "$RATE_NUM" != "N/A" ] && [ -n "$RATE_NUM" ]; then
        if [ -z "$BEST_PING_RATE" ] || (( $(echo "$RATE_NUM > $BEST_PING_RATE" | bc -l) )); then
            BEST_PING_RATE="$RATE_NUM"
        fi
        if [ -z "$WORST_PING_RATE" ] || (( $(echo "$RATE_NUM < $WORST_PING_RATE" | bc -l) )); then
            WORST_PING_RATE="$RATE_NUM"
        fi
    fi
done

# Save analysis for later use
if [ -n "$BEST_PING_RATE" ] || [ -n "$WORST_PING_RATE" ]; then
    echo "BEST_PING_RATE=${BEST_PING_RATE:-}" > "$PING_ANALYSIS_TMP"
    echo "WORST_PING_RATE=${WORST_PING_RATE:-}" >> "$PING_ANALYSIS_TMP"
fi

# Add ping test results section
if [ -f "$PING_RESULTS_TMP" ]; then
    cat >> "$RESULTS_FILE" <<EOF

---

## Ping Test Results (${PING_DURATION} seconds)

| Test Scenario | Pings Sent | Pings Received | Success Rate | Min RTT (ms) | Avg RTT (ms) | Max RTT (ms) | Status | Notes |
|---------------|------------|----------------|--------------|--------------|--------------|--------------|--------|-------|
EOF
    
    # Append ping test results
    while IFS='|' read -r scenario_name transmitted received success_rate min_rtt avg_rtt max_rtt status notes; do
        echo "| $scenario_name | $transmitted | $received | $success_rate | $min_rtt | $avg_rtt | $max_rtt | $status | $notes |" >> "$RESULTS_FILE"
    done < "$PING_RESULTS_TMP"
    
    rm -f "$PING_RESULTS_TMP"
else
    cat >> "$RESULTS_FILE" <<EOF

---

## Ping Test Results (${PING_DURATION} seconds)

*No ping test results available*

EOF
fi

# Wait for stabilization before starting bandwidth tests
echo ""
echo "Ping tests completed. Waiting 3 seconds for system stabilization..."
sleep 3

# Now run all bandwidth tests concurrently
echo ""
echo "=== Starting Concurrent Bandwidth Tests ==="
echo "Running 4 bandwidth tests concurrently (${BANDWIDTH_DURATION} seconds each)..."
echo ""

# Create temporary directory for bandwidth test outputs
BW_TEMP_DIR=$(mktemp -d)
trap "rm -rf $BW_TEMP_DIR" EXIT

# Array to store bandwidth test PIDs
declare -a BW_PIDS=()
declare -a BW_SCENARIOS=()

# Start all bandwidth tests in background
for scenario in "${SCENARIOS[@]}"; do
    IFS=':' read -r client_type interface client_ip server_ip <<< "$scenario"
    CONTAINER_NAME="client-${client_type}"
    SCENARIO_NAME=$(echo "$client_type" | sed 's/-/ /g' | awk '{for(i=1;i<=NF;i++)sub(/./,toupper(substr($i,1,1)),$i)}1')
    
    # Create temp file for this bandwidth test's output
    BW_OUTPUT_FILE="${BW_TEMP_DIR}/${client_type}.bw"
    
    echo "Starting bandwidth test for $SCENARIO_NAME to ${server_ip}..."
    
    # Run bandwidth test in background and capture output
    # Use timeout to prevent docker exec from hanging
    (
        timeout $BANDWIDTH_TIMEOUT docker exec "$CONTAINER_NAME" /scripts/common/bandwidth-test-speedtest.py $BANDWIDTH_DURATION > "$BW_OUTPUT_FILE" 2>&1
        EXIT_CODE=$?
        echo $EXIT_CODE > "${BW_OUTPUT_FILE}.exit"
        if [ $EXIT_CODE -eq 124 ]; then
            echo "TIMEOUT: docker exec timed out after ${BANDWIDTH_TIMEOUT} seconds" >> "$BW_OUTPUT_FILE"
        fi
    ) &
    
    BW_PID=$!
    BW_PIDS+=($BW_PID)
    BW_SCENARIOS+=("$client_type|$SCENARIO_NAME|$BW_OUTPUT_FILE")
done

echo ""
echo "All bandwidth tests started. Waiting for completion (speedtest typically takes 30-45 seconds)..."
echo ""

# Wait for all bandwidth tests to complete
START_WAIT=$(date +%s)
for i in "${!BW_PIDS[@]}"; do
    pid="${BW_PIDS[$i]}"
    scenario_info="${BW_SCENARIOS[$i]}"
    IFS='|' read -r client_type scenario_name bw_output_file <<< "$scenario_info"
    
    # Wait for this process with timeout
    ELAPSED=0
    while kill -0 "$pid" 2>/dev/null; do
        sleep 2
        ELAPSED=$(($(date +%s) - $START_WAIT))
        if [ $ELAPSED -ge $BANDWIDTH_TIMEOUT ]; then
            echo "WARNING: Bandwidth test for $scenario_name timed out after ${BANDWIDTH_TIMEOUT} seconds, killing process..."
            kill -TERM "$pid" 2>/dev/null || true
            sleep 2
            kill -KILL "$pid" 2>/dev/null || true
            break
        fi
    done
    
    # Wait for the process to finish (should be immediate if already done)
    wait "$pid" 2>/dev/null || true
done

echo "All bandwidth tests completed. Collecting results..."
echo ""

# Parse all bandwidth test results
BW_RESULTS_TMP="${RESULTS_FILE}.bw"
rm -f "$BW_RESULTS_TMP"
BW_ANALYSIS_TMP="${RESULTS_FILE}.bw_analysis"

# Initialize analysis variables
BEST_UPLOAD_MBPS=""
BEST_DOWNLOAD_MBPS=""

for bw_info in "${BW_SCENARIOS[@]}"; do
    IFS='|' read -r client_type scenario_name bw_output_file <<< "$bw_info"
    CONTAINER_NAME="client-${client_type}"
    
    # Read bandwidth test output
    if [ -f "$bw_output_file" ]; then
        BW_OUTPUT=$(cat "$bw_output_file")
        EXIT_CODE=$(cat "${bw_output_file}.exit" 2>/dev/null || echo "1")
    else
        BW_OUTPUT="BANDWIDTH_TEST_FAILED"
        EXIT_CODE="1"
    fi
    
    # Parse bandwidth test results
    if echo "$BW_OUTPUT" | grep -q "BANDWIDTH_TEST_RESULTS"; then
        BW_UPLOAD_MBPS=$(echo "$BW_OUTPUT" | grep "^UPLOAD_MBPS=" | cut -d'=' -f2)
        BW_DOWNLOAD_MBPS=$(echo "$BW_OUTPUT" | grep "^DOWNLOAD_MBPS=" | cut -d'=' -f2)
        BW_UPLOAD_KBPS=$(echo "$BW_OUTPUT" | grep "^UPLOAD_KBPS=" | cut -d'=' -f2)
        BW_DOWNLOAD_KBPS=$(echo "$BW_OUTPUT" | grep "^DOWNLOAD_KBPS=" | cut -d'=' -f2)
        BW_STATUS=$(echo "$BW_OUTPUT" | grep "^STATUS=" | cut -d'=' -f2)
        
        # Determine bandwidth test status
        if [ -n "$BW_UPLOAD_MBPS" ] && [ "$BW_UPLOAD_MBPS" != "0.00" ] || [ -n "$BW_DOWNLOAD_MBPS" ] && [ "$BW_DOWNLOAD_MBPS" != "0.00" ]; then
            if [ "$BW_STATUS" = "Success" ]; then
                BW_TEST_STATUS="✅ Success"
            elif [ "$BW_STATUS" = "Partial" ]; then
                BW_TEST_STATUS="⚠️ Partial"
            else
                BW_TEST_STATUS="❌ Failed"
            fi
        else
            BW_TEST_STATUS="❌ Failed"
            BW_UPLOAD_MBPS="0.00"
            BW_DOWNLOAD_MBPS="0.00"
            BW_UPLOAD_KBPS="0.00"
            BW_DOWNLOAD_KBPS="0.00"
        fi
        
        # Display bandwidth test summary
        echo "=== $scenario_name Bandwidth Test Results ==="
        echo "$BW_OUTPUT" | grep -A 5 "=== Bandwidth Test Results ===" || true
        echo ""
    else
        BW_TEST_STATUS="❌ Failed"
        BW_UPLOAD_MBPS="0.00"
        BW_DOWNLOAD_MBPS="0.00"
        BW_UPLOAD_KBPS="0.00"
        BW_DOWNLOAD_KBPS="0.00"
        echo "ERROR: Bandwidth test failed for $scenario_name"
        echo "$BW_OUTPUT" | head -20
        echo ""
    fi
    
    # Store bandwidth results
    echo "$scenario_name|${BW_UPLOAD_MBPS}|${BW_DOWNLOAD_MBPS}|${BW_UPLOAD_KBPS}|${BW_DOWNLOAD_KBPS}|$BW_TEST_STATUS" >> "$BW_RESULTS_TMP"
    
    # Calculate bandwidth test analysis
    if [ -n "$BW_UPLOAD_MBPS" ] && [ "$BW_UPLOAD_MBPS" != "0.00" ] && [ "$BW_UPLOAD_MBPS" != "N/A" ]; then
        UPLOAD_NUM=$(echo "$BW_UPLOAD_MBPS" | xargs)
        if [ -z "$BEST_UPLOAD_MBPS" ] || (( $(echo "$UPLOAD_NUM > $BEST_UPLOAD_MBPS" | bc -l) )); then
            BEST_UPLOAD_MBPS="$UPLOAD_NUM"
        fi
    fi
    if [ -n "$BW_DOWNLOAD_MBPS" ] && [ "$BW_DOWNLOAD_MBPS" != "0.00" ] && [ "$BW_DOWNLOAD_MBPS" != "N/A" ]; then
        DOWNLOAD_NUM=$(echo "$BW_DOWNLOAD_MBPS" | xargs)
        if [ -z "$BEST_DOWNLOAD_MBPS" ] || (( $(echo "$DOWNLOAD_NUM > $BEST_DOWNLOAD_MBPS" | bc -l) )); then
            BEST_DOWNLOAD_MBPS="$DOWNLOAD_NUM"
        fi
    fi
done

# Save analysis for later use
if [ -n "$BEST_UPLOAD_MBPS" ] || [ -n "$BEST_DOWNLOAD_MBPS" ]; then
    echo "BEST_UPLOAD_MBPS=${BEST_UPLOAD_MBPS:-}" > "$BW_ANALYSIS_TMP"
    echo "BEST_DOWNLOAD_MBPS=${BEST_DOWNLOAD_MBPS:-}" >> "$BW_ANALYSIS_TMP"
fi

# Add bandwidth test results section
if [ -f "$BW_RESULTS_TMP" ]; then
    cat >> "$RESULTS_FILE" <<EOF

---

## Bandwidth Test Results (speedtest-cli through tunnel)

| Test Scenario | Upload (Mbps) | Download (Mbps) | Upload (Kbps) | Download (Kbps) | Status |
|---------------|---------------|-----------------|---------------|----------------|--------|
EOF
    
    # Append bandwidth test results
    while IFS='|' read -r scenario_name upload_mbps download_mbps upload_kbps download_kbps status; do
        echo "| $scenario_name | $upload_mbps | $download_mbps | $upload_kbps | $download_kbps | $status |" >> "$RESULTS_FILE"
    done < "$BW_RESULTS_TMP"
    
    rm -f "$BW_RESULTS_TMP"
else
    cat >> "$RESULTS_FILE" <<EOF

---

## Bandwidth Test Results (speedtest-cli through tunnel)

*No bandwidth test results available*

EOF
fi

# Add summary
cat >> "$RESULTS_FILE" <<EOF

---

## Summary

Test completed at $(date)

### Handshake Test Analysis

- **Fastest handshake:** $(grep -v "N/A\|Timeout" "$RESULTS_FILE" | grep "✅" | grep -v "Ping Test\|Bandwidth Test" | sort -t'|' -k3 -n | head -1 | awk -F'|' '{print $2}' | xargs || echo "N/A")
- **Slowest handshake:** $(grep -v "N/A\|Timeout" "$RESULTS_FILE" | grep "✅" | grep -v "Ping Test\|Bandwidth Test" | sort -t'|' -k3 -n | tail -1 | awk -F'|' '{print $2}' | xargs || echo "N/A")

### Ping Test Analysis

EOF

# Add ping test analysis if results exist
PING_ANALYSIS_TMP="${RESULTS_FILE}.ping_analysis"
if [ -f "$PING_ANALYSIS_TMP" ]; then
    source "$PING_ANALYSIS_TMP"
    if [ -n "$BEST_PING_RATE" ] && [ "$BEST_PING_RATE" != "" ]; then
        echo "- **Best ping success rate:** ${BEST_PING_RATE}%" >> "$RESULTS_FILE"
    fi
    if [ -n "$WORST_PING_RATE" ] && [ "$WORST_PING_RATE" != "" ]; then
        echo "- **Worst ping success rate:** ${WORST_PING_RATE}%" >> "$RESULTS_FILE"
    fi
    rm -f "$PING_ANALYSIS_TMP"
fi

# Add bandwidth test analysis if results exist
BW_ANALYSIS_TMP="${RESULTS_FILE}.bw_analysis"
if [ -f "$BW_ANALYSIS_TMP" ]; then
    source "$BW_ANALYSIS_TMP"
    cat >> "$RESULTS_FILE" <<EOF

### Bandwidth Test Analysis

EOF
    if [ -n "$BEST_UPLOAD_MBPS" ] && [ "$BEST_UPLOAD_MBPS" != "" ]; then
        echo "- **Best upload bandwidth:** ${BEST_UPLOAD_MBPS} Mbps" >> "$RESULTS_FILE"
    fi
    if [ -n "$BEST_DOWNLOAD_MBPS" ] && [ "$BEST_DOWNLOAD_MBPS" != "" ]; then
        echo "- **Best download bandwidth:** ${BEST_DOWNLOAD_MBPS} Mbps" >> "$RESULTS_FILE"
    fi
    rm -f "$BW_ANALYSIS_TMP"
fi

cat >> "$RESULTS_FILE" <<EOF

### Notes

- Handshake times are measured from when wg-quick/awg-quick is executed to first successful handshake
- Stress handshake test rapidly activates and deactivates the interface ${STRESS_ITERATIONS} times, measuring average time to first handshake
- Ping test pings google.com for ${PING_DURATION} seconds to verify tunnel connectivity
- Ping tests run after handshake tests complete with 3-second stabilization delay to ensure no interference
- Bandwidth tests measure actual internet connectivity using speedtest-cli through the WireGuard tunnel
- Bandwidth tests run after ping tests complete with 3-second stabilization delay
- Speedtest-cli tests real-world performance and avoids TCP-over-TCP issues
- TCP tunneling adds overhead but enables connectivity in UDP-blocked networks
- Results may vary based on system load, network conditions, and speedtest server location

EOF

echo ""
echo "=== Test Complete ==="
echo "Results saved to: $RESULTS_FILE"
echo ""
echo "View results:"
echo "  cat $RESULTS_FILE"
echo ""
echo "To stop containers:"
echo "  cd $DOCKER_DIR && docker-compose down"