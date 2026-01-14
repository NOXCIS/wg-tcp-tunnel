#!/bin/bash
# Generate WireGuard or AmneziaWG configuration

set -e

INTERFACE_NAME="$1"
WG_TYPE="$2"  # wg or awg
IS_SERVER="$3"  # true or false
CLIENT_IP="$4"
SERVER_IP="${5:-10.0.0.1}"
LISTEN_PORT="$6"
SERVER_ENDPOINT="$7"
USE_TCP_TUNNEL="${8:-false}"
TCP_TUNNEL_PORT="${9:-}"

WG_KEYS_DIR="${WG_KEYS_DIR:-/wg-keys}"
WG_CONFIG_DIR="/etc/wireguard"
CONFIG_FILE="${WG_CONFIG_DIR}/${INTERFACE_NAME}.conf"

if [ -z "$INTERFACE_NAME" ] || [ -z "$WG_TYPE" ] || [ -z "$IS_SERVER" ]; then
    echo "Usage: $0 <interface_name> <wg|awg> <true|false> [client_ip] [server_ip] [listen_port] [server_endpoint] [use_tcp_tunnel] [tcp_tunnel_port]"
    exit 1
fi

mkdir -p "$WG_CONFIG_DIR"

# Generate keys if needed
if [ "$IS_SERVER" = "true" ]; then
    PRIVATE_KEY=$(/scripts/common/generate-keys.sh "$INTERFACE_NAME" server | tr -d '\n\r')
    PUBLIC_KEY=$(cat "${WG_KEYS_DIR}/${INTERFACE_NAME}.pub" | tr -d '\n\r')
else
    PRIVATE_KEY=$(/scripts/common/generate-keys.sh "${INTERFACE_NAME}-client" client | tr -d '\n\r')
    PUBLIC_KEY=$(cat "${WG_KEYS_DIR}/${INTERFACE_NAME}-client.pub" | tr -d '\n\r')
    
    # Wait for server public key if it doesn't exist
    SERVER_PUB_KEY_FILE="${WG_KEYS_DIR}/${INTERFACE_NAME}.pub"
    if [ ! -f "$SERVER_PUB_KEY_FILE" ]; then
        echo "Waiting for server public key: $SERVER_PUB_KEY_FILE"
        TIMEOUT=120
        ELAPSED=0
        while [ ! -f "$SERVER_PUB_KEY_FILE" ]; do
            if [ $ELAPSED -ge $TIMEOUT ]; then
                echo "Timeout waiting for server public key"
                exit 1
            fi
            sleep 1
            ELAPSED=$((ELAPSED + 1))
        done
    fi
    SERVER_PUBLIC_KEY=$(cat "$SERVER_PUB_KEY_FILE" | tr -d '\n\r')
fi

# Determine endpoint
if [ "$IS_SERVER" = "true" ]; then
    ENDPOINT=""
else
    if [ "$USE_TCP_TUNNEL" = "true" ]; then
        # When using TCP tunnel, endpoint points to localhost where wg-tcp-tunnel listens
        ENDPOINT="127.0.0.1:${TCP_TUNNEL_PORT:-51822}"
    else
        ENDPOINT="${SERVER_ENDPOINT:-server:${LISTEN_PORT:-51820}}"
    fi
fi

# Get AmneziaWG parameters if needed
if [ "$WG_TYPE" = "awg" ]; then
    AWG_PARAMS=$(/scripts/common/generate-awg-params.sh "$INTERFACE_NAME")
    Jc=$(echo "$AWG_PARAMS" | grep "^Jc=" | cut -d= -f2 | tr -d ' \t\r\n')
    Jmin=$(echo "$AWG_PARAMS" | grep "^Jmin=" | cut -d= -f2 | tr -d ' \t\r\n')
    Jmax=$(echo "$AWG_PARAMS" | grep "^Jmax=" | cut -d= -f2 | tr -d ' \t\r\n')
    S1=$(echo "$AWG_PARAMS" | grep "^S1=" | cut -d= -f2 | tr -d ' \t\r\n')
    S2=$(echo "$AWG_PARAMS" | grep "^S2=" | cut -d= -f2 | tr -d ' \t\r\n')
    H1=$(echo "$AWG_PARAMS" | grep "^H1=" | cut -d= -f2 | tr -d ' \t\r\n')
    H2=$(echo "$AWG_PARAMS" | grep "^H2=" | cut -d= -f2 | tr -d ' \t\r\n')
    H3=$(echo "$AWG_PARAMS" | grep "^H3=" | cut -d= -f2 | tr -d ' \t\r\n')
    H4=$(echo "$AWG_PARAMS" | grep "^H4=" | cut -d= -f2 | tr -d ' \t\r\n')
fi

# Determine MTU based on whether TCP tunnel is used
# Tunneled interfaces need lower MTU (1280) due to TCP overhead
if [ "$USE_TCP_TUNNEL" = "true" ]; then
    MTU=1280
else
    MTU=1420
fi

# Create configuration
if [ "$IS_SERVER" = "true" ]; then
    {
        echo "[Interface]"
        echo "PrivateKey = ${PRIVATE_KEY}"
        echo "Address = ${SERVER_IP}/24"
        echo "ListenPort = ${LISTEN_PORT:-51820}"
        # Set MTU for tunneled interfaces (server side also needs it if tunneled)
        if [ "$USE_TCP_TUNNEL" = "true" ]; then
            echo "MTU = ${MTU}"
        fi
        if [ "$WG_TYPE" = "awg" ]; then
            echo "Jc = ${Jc}"
            echo "Jmin = ${Jmin}"
            echo "Jmax = ${Jmax}"
            echo "S1 = ${S1}"
            echo "S2 = ${S2}"
            echo "H1 = ${H1}"
            echo "H2 = ${H2}"
            echo "H3 = ${H3}"
            echo "H4 = ${H4}"
        fi
    } > "$CONFIG_FILE"
else
    {
        echo "[Interface]"
        echo "PrivateKey = ${PRIVATE_KEY}"
        echo "Address = ${CLIENT_IP}/24"
        # Set MTU for tunneled interfaces
        if [ "$USE_TCP_TUNNEL" = "true" ]; then
            echo "MTU = ${MTU}"
        fi
        if [ "$WG_TYPE" = "awg" ]; then
            echo "Jc = ${Jc}"
            echo "Jmin = ${Jmin}"
            echo "Jmax = ${Jmax}"
            echo "S1 = ${S1}"
            echo "S2 = ${S2}"
            echo "H1 = ${H1}"
            echo "H2 = ${H2}"
            echo "H3 = ${H3}"
            echo "H4 = ${H4}"
        fi
        echo ""
        echo "[Peer]"
        echo "PublicKey = ${SERVER_PUBLIC_KEY}"
        echo "AllowedIPs = ${SERVER_IP}/32"
        echo "Endpoint = ${ENDPOINT}"
        echo "PersistentKeepalive = 25"
    } > "$CONFIG_FILE"
fi

chmod 600 "$CONFIG_FILE"
echo "Created configuration: $CONFIG_FILE"
