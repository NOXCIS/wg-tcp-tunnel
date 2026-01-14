#!/bin/bash
# Standalone script to run stress handshake test
# Usage: ./run-stress-test.sh [client_type|all-tunneled] [iterations]
# client_type: wg-no-tunnel, wg-tunnel, awg-no-tunnel, awg-tunnel
# all-tunneled: run for both wg-tunnel and awg-tunnel
# iterations: number of iterations (default: 100)
# Default: runs for both tunneled containers (wg-tunnel and awg-tunnel)

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOCKER_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

CLIENT_TYPE="${1:-all-tunneled}"
ITERATIONS="${2:-100}"

# Function to run stress test for a specific client type
run_stress_test() {
    local client_type="$1"
    local iterations="$2"
    
    # Map client types to interface names and WG types (using case statement for compatibility)
    case "$client_type" in
        "wg-no-tunnel")
            interface="wg1"
            wg_type="wg"
            ;;
        "wg-tunnel")
            interface="wg2"
            wg_type="wg"
            ;;
        "awg-no-tunnel")
            interface="awg1"
            wg_type="awg"
            ;;
        "awg-tunnel")
            interface="awg2"
            wg_type="awg"
            ;;
        *)
            echo "Error: Unknown client type: $client_type"
            echo "Valid types: wg-no-tunnel, wg-tunnel, awg-no-tunnel, awg-tunnel"
            return 1
            ;;
    esac
    
    local container_name="client-${client_type}"
    
    echo "=== Stress Handshake Test ==="
    echo "Client Type: $client_type"
    echo "Interface: $interface"
    echo "WG Type: $wg_type"
    echo "Iterations: $iterations"
    echo ""
    
    # Check if container is running
    if ! docker ps --format '{{.Names}}' | grep -q "^${container_name}$"; then
        echo "Error: Container $container_name is not running"
        echo "Please start the containers first:"
        echo "  cd $DOCKER_DIR && docker-compose up -d"
        return 1
    fi
    
    echo "Running stress test in container $container_name..."
    echo ""
    
    # Run the stress test
    docker exec "$container_name" /scripts/common/stress-handshake-test.sh "$interface" "$wg_type" "$iterations" 30
    
    echo ""
    echo "---"
    echo ""
}

# Check if running for all tunneled containers
if [ "$CLIENT_TYPE" = "all-tunneled" ]; then
    echo "Running stress tests for all tunneled containers..."
    echo ""
    run_stress_test "wg-tunnel" "$ITERATIONS"
    run_stress_test "awg-tunnel" "$ITERATIONS"
    echo "All tunneled stress tests completed!"
else
    # Run for single client type
    run_stress_test "$CLIENT_TYPE" "$ITERATIONS"
fi
