#!/bin/bash
# Generate AmneziaWG obfuscation parameters
# This ensures consistent parameters between server and client

set -e

INTERFACE_NAME="$1"
WG_KEYS_DIR="${WG_KEYS_DIR:-/wg-keys}"
PARAMS_FILE="${WG_KEYS_DIR}/${INTERFACE_NAME}.awg-params"

# Cryptographically secure random generator for a range
secure_rand_range() {
    local min=$1
    local max=$2
    local range=$((max - min + 1))
    local bytes_needed=4
    local random_bytes=$(od -An -N$bytes_needed -tu4 /dev/urandom 2>/dev/null | tr -d ' ' || echo "0")
    if [ -z "$random_bytes" ] || [ "$random_bytes" = "0" ]; then
        # Fallback to $RANDOM if /dev/urandom fails
        random_bytes=$((RANDOM % range))
    else
        random_bytes=$((random_bytes % range))
    fi
    echo $((min + random_bytes))
}

# If parameters file exists, use existing values (for consistency between server/client)
if [ -f "$PARAMS_FILE" ]; then
    source "$PARAMS_FILE"
else
    # Generate new parameters
    # Generate Jc (1 ≤ Jc ≤ 128; recommended 3 to 10)
    Jc=$(secure_rand_range 3 10)
    
    # Generate Jmin and Jmax (Jmin < Jmax; Jmax ≤ 1280; recommended Jmin=50, Jmax=1000)
    Jmin=$(secure_rand_range 50 500)
    Jmax=$(secure_rand_range $((Jmin + 1)) 1000)
    
    # Generate S1 and S2 (S1 < 1280, S2 < 1280; S1 + 56 ≠ S2; recommended 15 ≤ S1, S2 ≤ 150)
    while :; do
        S1=$(secure_rand_range 15 150)
        S2=$(secure_rand_range 15 150)
        [ $((S1 + 56)) -ne $S2 ] && break
    done
    
    # Generate unique H1, H2, H3, and H4 (5 ≤ H ≤ 2147483647)
    declare -A unique_hashes
    for h in H1 H2 H3 H4; do
        while :; do
            val=$(secure_rand_range 5 2147483647)
            if [ -z "${unique_hashes[$val]}" ]; then
                unique_hashes[$val]=1
                eval "$h=$val"
                break
            fi
        done
    done
    
    # Save parameters for reuse
    cat > "$PARAMS_FILE" <<EOF
Jc=$Jc
Jmin=$Jmin
Jmax=$Jmax
S1=$S1
S2=$S2
H1=$H1
H2=$H2
H3=$H3
H4=$H4
EOF
    chmod 600 "$PARAMS_FILE"
fi

# Output parameters (ensure no extra whitespace)
printf "Jc=%s\n" "$Jc"
printf "Jmin=%s\n" "$Jmin"
printf "Jmax=%s\n" "$Jmax"
printf "S1=%s\n" "$S1"
printf "S2=%s\n" "$S2"
printf "H1=%s\n" "$H1"
printf "H2=%s\n" "$H2"
printf "H3=%s\n" "$H3"
printf "H4=%s\n" "$H4"
