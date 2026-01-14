#!/bin/bash
# Server entrypoint script

set -e

WG_KEYS_DIR="/wg-keys"
WG_CONFIG_DIR="/etc/wireguard"

echo "=== WireGuard TCP Tunnel Test Server ==="

# Function to add peer to interface
add_peer_to_interface() {
    local interface="$1"
    local client_ip="$2"
    local client_pub_key="$3"
    
    # Determine if it's WireGuard or AmneziaWG
    if [[ "$interface" == wg* ]]; then
        wg set "$interface" peer "$client_pub_key" allowed-ips "${client_ip}/32" persistent-keepalive 25
    elif [[ "$interface" == awg* ]]; then
        awg set "$interface" peer "$client_pub_key" allowed-ips "${client_ip}/32" persistent-keepalive 25
    else
        echo "Unknown interface type: $interface"
        return 1
    fi
    echo "Added peer ${client_ip} to ${interface}"
}

# Generate server keys and configs for 3 WireGuard interfaces
for i in 1 2 3; do
    INTERFACE="wg${i}"
    PORT=$((51820 + i - 1))
    SERVER_IP="10.${i}.0.1"
    
    # wg2 is the tunneled interface
    if [ "$i" -eq 2 ]; then
        USE_TCP_TUNNEL="true"
    else
        USE_TCP_TUNNEL="false"
    fi
    
    echo "Setting up ${INTERFACE} on port ${PORT}..."
    /scripts/common/generate-config.sh "$INTERFACE" "wg" "true" "" "$SERVER_IP" "$PORT" "" "$USE_TCP_TUNNEL"
    
    # Start WireGuard interface
    wg-quick up "$INTERFACE" || true
    echo "Started ${INTERFACE}"
done

# Generate server keys and configs for 3 AmneziaWG interfaces
# AmneziaWG requires configs in /etc/amnezia/amneziawg/
mkdir -p /etc/amnezia/amneziawg

for i in 1 2 3; do
    INTERFACE="awg${i}"
    PORT=$((51830 + i - 1))
    SERVER_IP="10.$((i + 3)).0.1"
    
    # awg2 is the tunneled interface
    if [ "$i" -eq 2 ]; then
        USE_TCP_TUNNEL="true"
    else
        USE_TCP_TUNNEL="false"
    fi
    
    echo "Setting up ${INTERFACE} on port ${PORT}..."
    /scripts/common/generate-config.sh "$INTERFACE" "awg" "true" "" "$SERVER_IP" "$PORT" "" "$USE_TCP_TUNNEL"
    
    # Create symlink for AmneziaWG
    ln -sf "/etc/wireguard/${INTERFACE}.conf" "/etc/amnezia/amneziawg/${INTERFACE}.conf"
    
    # Start AmneziaWG interface
    awg-quick up "$INTERFACE" || true
    echo "Started ${INTERFACE}"
done

# Start wg-tcp-tunnel servers for interfaces that need TCP tunneling
echo "Starting wg-tcp-tunnel servers..."

# TCP tunnel for wg2 (WireGuard with TCP) - port 51821
wg-tcp-tunnel --src-tcp=0.0.0.0:51821 --dst-udp=127.0.0.1:51821 -q &
TCP_TUNNEL_PID_WG2=$!

# TCP tunnel for awg2 (AmneziaWG with TCP) - port 51831
wg-tcp-tunnel --src-tcp=0.0.0.0:51831 --dst-udp=127.0.0.1:51831 -q &
TCP_TUNNEL_PID_AWG2=$!

# Start iperf3 server for bandwidth testing
echo "Starting iperf3 server..."
iperf3 -s -D || true
echo "iperf3 server started"

echo "All services started. Waiting for client keys..."

# Wait for client public keys and add peers
# Client mappings:
# wg1 (no tunnel): 10.1.0.2
# wg2 (tunnel): 10.2.0.2
# awg1 (no tunnel): 10.4.0.2
# awg2 (tunnel): 10.5.0.2

declare -A CLIENT_MAPPINGS=(
    ["wg1-client"]="wg1:10.1.0.2"
    ["wg2-client"]="wg2:10.2.0.2"
    ["awg1-client"]="awg1:10.4.0.2"
    ["awg2-client"]="awg2:10.5.0.2"
)

for client_key_name in "${!CLIENT_MAPPINGS[@]}"; do
    IFS=':' read -r interface client_ip <<< "${CLIENT_MAPPINGS[$client_key_name]}"
    CLIENT_PUB_FILE="${WG_KEYS_DIR}/${client_key_name}.pub"
    
    echo "Waiting for ${client_key_name} public key..."
    TIMEOUT=120
    ELAPSED=0
    while [ ! -f "$CLIENT_PUB_FILE" ]; do
        if [ $ELAPSED -ge $TIMEOUT ]; then
            echo "Timeout waiting for ${client_key_name} public key"
            break
        fi
        sleep 1
        ELAPSED=$((ELAPSED + 1))
    done
    
    if [ -f "$CLIENT_PUB_FILE" ]; then
        CLIENT_PUB_KEY=$(cat "$CLIENT_PUB_FILE")
        add_peer_to_interface "$interface" "$client_ip" "$CLIENT_PUB_KEY"
    fi
done

echo "Server ready. All peers configured."

# Keep running - use a signal handler and monitor background processes
cleanup() {
    echo "Shutting down server..."
    kill $TCP_TUNNEL_PID_WG2 $TCP_TUNNEL_PID_AWG2 2>/dev/null || true
    exit 0
}

trap cleanup SIGTERM SIGINT

# Monitor background processes and keep container running
while true; do
    # Check if TCP tunnel processes are still running
    if ! kill -0 $TCP_TUNNEL_PID_WG2 2>/dev/null; then
        echo "Warning: wg-tcp-tunnel for wg2 has stopped"
    fi
    if ! kill -0 $TCP_TUNNEL_PID_AWG2 2>/dev/null; then
        echo "Warning: wg-tcp-tunnel for awg2 has stopped"
    fi
    sleep 10
done