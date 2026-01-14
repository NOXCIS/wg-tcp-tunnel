#!/bin/bash
# Client entrypoint script

set -e

CLIENT_TYPE="$1"  # wg-no-tunnel, wg-tunnel, awg-no-tunnel, awg-tunnel
INTERFACE_NAME="$2"
SERVER_ENDPOINT="$3"
CLIENT_IP="$4"
SERVER_IP="$5"
LISTEN_PORT="$6"
USE_TCP_TUNNEL="${7:-false}"
TCP_TUNNEL_PORT="${8:-51822}"

if [ -z "$CLIENT_TYPE" ] || [ -z "$INTERFACE_NAME" ]; then
    echo "Usage: $0 <client_type> <interface_name> <server_endpoint> <client_ip> <server_ip> <listen_port> [use_tcp_tunnel] [tcp_tunnel_port]"
    exit 1
fi

echo "=== WireGuard TCP Tunnel Test Client: ${CLIENT_TYPE} ==="

# Determine WireGuard type
if [[ "$CLIENT_TYPE" == *"awg"* ]]; then
    WG_TYPE="awg"
    WG_CMD="awg-quick"
else
    WG_TYPE="wg"
    WG_CMD="wg-quick"
fi

# Generate client configuration
/scripts/common/generate-config.sh \
    "$INTERFACE_NAME" \
    "$WG_TYPE" \
    "false" \
    "$CLIENT_IP" \
    "$SERVER_IP" \
    "$LISTEN_PORT" \
    "$SERVER_ENDPOINT" \
    "$USE_TCP_TUNNEL" \
    "$TCP_TUNNEL_PORT"

# Share public key with server
CLIENT_KEY_NAME="${INTERFACE_NAME}-client"
CLIENT_PUB_FILE="${WG_KEYS_DIR}/${CLIENT_KEY_NAME}.pub"
if [ -f "$CLIENT_PUB_FILE" ]; then
    echo "Client public key available: $(cat $CLIENT_PUB_FILE)"
else
    echo "Warning: Client public key not found"
fi

# Function to start wg-tcp-tunnel (defined here so it's available for restarts)
start_tcp_tunnel() {
    if [ -z "$SERVER_ENDPOINT_RESOLVED" ] || [ -z "$TCP_TUNNEL_PORT" ]; then
        echo "Error: Cannot start TCP tunnel - missing configuration"
        return 1
    fi
    # Add verbose logging (-vv for debug level) and output to console
    # -v = info level, -vv = debug level, -vvv = trace level
    # Output to stderr (which appears in docker logs) and also save to file
    # Using exec in subshell to redirect both stdout and stderr to stderr (for docker logs) and log file
    (wg-tcp-tunnel \
        --src-udp=127.0.0.1:${TCP_TUNNEL_PORT} \
        --dst-tcp=${SERVER_ENDPOINT_RESOLVED} \
        -vv \
        2>&1 | tee -a /tmp/wg-tcp-tunnel.log 1>&2) &
    echo $!
}

# Start TCP tunnel client if needed
if [ "$USE_TCP_TUNNEL" = "true" ]; then
    echo "Starting wg-tcp-tunnel client..."
    
    # SERVER_ENDPOINT should already be in IP:port format from docker-compose
    # But if it's a hostname, resolve it using Docker's DNS
    if [[ "$SERVER_ENDPOINT" == *:* ]]; then
        SERVER_HOST=$(echo "$SERVER_ENDPOINT" | cut -d: -f1)
        SERVER_PORT=$(echo "$SERVER_ENDPOINT" | cut -d: -f2)
        
        # Check if it's already an IP address
        if [[ "$SERVER_HOST" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
            SERVER_ENDPOINT_RESOLVED="$SERVER_ENDPOINT"
        else
            # It's a hostname, resolve it using getent (uses Docker DNS)
            SERVER_IP=$(getent hosts "$SERVER_HOST" 2>/dev/null | awk '{print $1}' | head -1)
            if [ -z "$SERVER_IP" ]; then
                # Fallback: try ping to get IP (Docker network DNS)
                SERVER_IP=$(ping -c 1 -W 1 "$SERVER_HOST" 2>/dev/null | grep -oP '(\d+\.){3}\d+' | head -1)
            fi
            if [ -z "$SERVER_IP" ]; then
                echo "Error: Could not resolve hostname $SERVER_HOST to IP address"
                exit 1
            fi
            SERVER_ENDPOINT_RESOLVED="${SERVER_IP}:${SERVER_PORT}"
            echo "Resolved $SERVER_HOST to $SERVER_IP"
        fi
    else
        SERVER_ENDPOINT_RESOLVED="$SERVER_ENDPOINT"
    fi
    
    echo "Connecting to TCP tunnel at ${SERVER_ENDPOINT_RESOLVED}"
    
    TCP_TUNNEL_PID=$(start_tcp_tunnel)
    sleep 2
    
    # Verify the process is still running
    if ! kill -0 $TCP_TUNNEL_PID 2>/dev/null; then
        echo "Error: wg-tcp-tunnel failed to start"
        echo "Last log entries:"
        tail -30 /tmp/wg-tcp-tunnel.log 2>/dev/null || echo "No log file available"
        exit 1
    fi
    
    echo "TCP tunnel client started on port ${TCP_TUNNEL_PORT} (PID: $TCP_TUNNEL_PID)"
    echo "wg-tcp-tunnel logs available at: /tmp/wg-tcp-tunnel.log"
fi

# Start WireGuard/AmneziaWG interface
echo "Starting ${WG_TYPE} interface ${INTERFACE_NAME}..."

# For AmneziaWG, create symlink if needed
if [ "$WG_TYPE" = "awg" ]; then
    mkdir -p /etc/amnezia/amneziawg
    ln -sf "/etc/wireguard/${INTERFACE_NAME}.conf" "/etc/amnezia/amneziawg/${INTERFACE_NAME}.conf"
fi

$WG_CMD up "$INTERFACE_NAME" || {
    echo "Failed to start ${INTERFACE_NAME}"
    exit 1
}

echo "Client ${CLIENT_TYPE} ready. Interface: ${INTERFACE_NAME}"

# Keep running - use a signal handler and infinite wait
cleanup() {
    echo "Shutting down client ${CLIENT_TYPE}..."
    if [ -n "$TCP_TUNNEL_PID" ]; then
        kill $TCP_TUNNEL_PID 2>/dev/null || true
    fi
    $WG_CMD down "$INTERFACE_NAME" 2>/dev/null || true
    exit 0
}

trap cleanup SIGTERM SIGINT

# Keep container running - monitor background processes if they exist
RESTART_COUNT=0
MAX_RESTARTS=10
RESTART_DELAY=2

while true; do
    # If TCP tunnel is running, check it's still alive
    if [ "$USE_TCP_TUNNEL" = "true" ] && [ -n "$TCP_TUNNEL_PID" ]; then
        if ! kill -0 $TCP_TUNNEL_PID 2>/dev/null; then
            # Process has stopped, try to get exit status
            wait $TCP_TUNNEL_PID 2>/dev/null
            EXIT_CODE=$?
            
            echo "Warning: wg-tcp-tunnel process has stopped (exit code: ${EXIT_CODE})"
            
            # Show recent log entries (more lines for verbose logging)
            if [ -f /tmp/wg-tcp-tunnel.log ]; then
                echo "Recent wg-tcp-tunnel log entries (last 30 lines):"
                tail -30 /tmp/wg-tcp-tunnel.log | sed 's/^/  /'
                echo "Full log available at: /tmp/wg-tcp-tunnel.log"
            fi
            
            # Attempt to restart if we haven't exceeded max restarts
            if [ $RESTART_COUNT -lt $MAX_RESTARTS ]; then
                RESTART_COUNT=$((RESTART_COUNT + 1))
                echo "Restarting wg-tcp-tunnel (attempt $RESTART_COUNT/$MAX_RESTARTS)..."
                sleep $RESTART_DELAY
                TCP_TUNNEL_PID=$(start_tcp_tunnel)
                sleep 2
                
                if kill -0 $TCP_TUNNEL_PID 2>/dev/null; then
                    echo "wg-tcp-tunnel restarted successfully (PID: $TCP_TUNNEL_PID)"
                    # Reset restart count on successful restart (allow more restarts if it keeps crashing)
                    RESTART_COUNT=0
                else
                    echo "Failed to restart wg-tcp-tunnel"
                fi
            else
                echo "Error: wg-tcp-tunnel has stopped and max restart attempts ($MAX_RESTARTS) reached"
                echo "Container will continue running but TCP tunnel is not available"
                # Clear PID to stop checking
                TCP_TUNNEL_PID=""
            fi
        fi
    fi
    sleep 10
done