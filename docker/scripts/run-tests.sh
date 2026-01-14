#!/bin/bash
# Main test runner script

set -e

RESULTS_DIR="${RESULTS_DIR:-/Users/nemo/Documents/Wiregate.org/wg-tcp-tunnel/docker/RESULTS}"
mkdir -p "$RESULTS_DIR"

RESULTS_FILE="${RESULTS_DIR}/test-results-$(date +%Y%m%d-%H%M%S).md"

echo "# WireGuard TCP Tunnel Handshake Performance Test Results" > "$RESULTS_FILE"
echo "" >> "$RESULTS_FILE"
echo "**Test Date:** $(date)" >> "$RESULTS_FILE"
echo "" >> "$RESULTS_FILE"
echo "## Test Configuration" >> "$RESULTS_FILE"
echo "" >> "$RESULTS_FILE"
echo "- Server: 1 container with 3 WireGuard + 3 AmneziaWG interfaces" >> "$RESULTS_FILE"
echo "- Clients: 4 containers (one per test scenario)" >> "$RESULTS_FILE"
echo "" >> "$RESULTS_FILE"
echo "## Test Scenarios" >> "$RESULTS_FILE"
echo "" >> "$RESULTS_FILE"
echo "1. WireGuard without TCP Tunneling" >> "$RESULTS_FILE"
echo "2. WireGuard with TCP Tunneling" >> "$RESULTS_FILE"
echo "3. AmneziaWG without TCP Tunneling" >> "$RESULTS_FILE"
echo "4. AmneziaWG with TCP Tunneling" >> "$RESULTS_FILE"
echo "" >> "$RESULTS_FILE"
echo "---" >> "$RESULTS_FILE"
echo "" >> "$RESULTS_FILE"
echo "## Results" >> "$RESULTS_FILE"
echo "" >> "$RESULTS_FILE"
echo "| Test Scenario | Handshake Time (seconds) | Status |" >> "$RESULTS_FILE"
echo "|---------------|--------------------------|--------|" >> "$RESULTS_FILE"

# Test scenarios
declare -a SCENARIOS=(
    "wg-no-tunnel:wg1:server:51820:10.1.0.2:10.1.0.1:false"
    "wg-tunnel:wg2:server:51821:10.2.0.2:10.2.0.1:true:51822"
    "awg-no-tunnel:awg1:server:51830:10.4.0.2:10.4.0.1:false"
    "awg-tunnel:awg2:server:51831:10.5.0.2:10.5.0.1:true:51823"
)

for scenario in "${SCENARIOS[@]}"; do
    IFS=':' read -r client_type interface server_endpoint listen_port client_ip server_ip use_tcp_tunnel tcp_tunnel_port <<< "$scenario"
    
    echo "Testing: $client_type..."
    
    # Run test in client container
    CONTAINER_NAME="client-${client_type}"
    
    # Wait for container to be ready and measure handshake
    sleep 5
    
    # Measure handshake time
    HANDSHAKE_TIME=$(docker exec "$CONTAINER_NAME" /scripts/common/measure-handshake.sh "$interface" 30 2>/dev/null || echo "TIMEOUT")
    
    if [ "$HANDSHAKE_TIME" = "TIMEOUT" ]; then
        STATUS="❌ Timeout"
    else
        STATUS="✅ Success"
    fi
    
    # Format scenario name
    SCENARIO_NAME=$(echo "$client_type" | sed 's/-/ /g' | awk '{for(i=1;i<=NF;i++)sub(/./,toupper(substr($i,1,1)),$i)}1')
    
    echo "| $SCENARIO_NAME | ${HANDSHAKE_TIME} | $STATUS |" >> "$RESULTS_FILE"
    echo "Completed: $client_type - ${HANDSHAKE_TIME}s"
done

echo "" >> "$RESULTS_FILE"
echo "---" >> "$RESULTS_FILE"
echo "" >> "$RESULTS_FILE"
echo "## Summary" >> "$RESULTS_FILE"
echo "" >> "$RESULTS_FILE"
echo "Test completed at $(date)" >> "$RESULTS_FILE"

echo ""
echo "Results saved to: $RESULTS_FILE"
cat "$RESULTS_FILE"