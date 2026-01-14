#!/bin/bash
# Generate WireGuard keys for testing

set -e

WG_KEYS_DIR="${WG_KEYS_DIR:-/wg-keys}"
INTERFACE_NAME="$1"
KEY_TYPE="${2:-server}"  # server or client

if [ -z "$INTERFACE_NAME" ]; then
    echo "Usage: $0 <interface_name> [server|client]"
    exit 1
fi

mkdir -p "$WG_KEYS_DIR"

PRIVATE_KEY_FILE="${WG_KEYS_DIR}/${INTERFACE_NAME}.key"
PUBLIC_KEY_FILE="${WG_KEYS_DIR}/${INTERFACE_NAME}.pub"

if [ ! -f "$PRIVATE_KEY_FILE" ]; then
    echo "Generating keys for ${INTERFACE_NAME} (${KEY_TYPE})..." >&2
    wg genkey > "$PRIVATE_KEY_FILE"
    wg pubkey < "$PRIVATE_KEY_FILE" > "$PUBLIC_KEY_FILE"
    chmod 600 "$PRIVATE_KEY_FILE"
    echo "Generated keys for ${INTERFACE_NAME}" >&2
else
    echo "Keys already exist for ${INTERFACE_NAME}" >&2
fi

# Output only the private key to stdout (for use in command substitution)
cat "$PRIVATE_KEY_FILE"