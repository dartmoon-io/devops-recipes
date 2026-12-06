#!/usr/bin/env bash
# wg-clients.sh
# Features:
#   - Add a WireGuard client (auto IP assignment)
#   - Remove a WireGuard client
#   - List existing clients with assigned IPs
#   - Backup wg0.conf before any modification
#   - Detect IP conflicts by checking wg0.conf AND wg live state
#   - Provide usage help when run without parameters
#   - Validate client names, validate the edited config and apply peer changes
#     live (wg syncconf) without dropping existing sessions

set -euo pipefail
umask 077

# --------------------------
# Configuration
# --------------------------
WG_INTERFACE="wg0"
WG_CONF_DIR="/etc/wireguard"
SERVER_CONF="${WG_CONF_DIR}/${WG_INTERFACE}.conf"

CLIENT_DIR="/home/raspberry"
CLIENT_OWNER="raspberry"

SERVER_PUBLIC_IP="EXTERNAL_IP_OR_DOMAIN"
SERVER_PORT="47111"

DNS_SERVER="8.8.8.8"
ALLOWED_IPS="192.168.1.0/24"

# Pi-hole recommended addressing
PREFIX4="10.100.0."
PREFIX6="fd08:4711::"

BACKUP_DIR="${WG_CONF_DIR}/backups"
LOCK_FILE="/run/lock/wg-clients.lock"

# Last backup taken by backup_conf (used to roll back a failed change)
BACKUP_FILE=""

# --------------------------
# Helper: print usage
# --------------------------
print_help() {
    echo ""
    echo "Usage:"
    echo "  $0 add <client_name>      - Add a new WireGuard client"
    echo "  $0 remove <client_name>   - Remove an existing client"
    echo "  $0 list                   - List all configured clients"
    echo ""
    echo "client_name: 1-32 characters, only A-Z a-z 0-9 _ -"
    echo ""
    exit 1
}

# --------------------------
# Validate client name
# --------------------------
validate_name() {
    local name="$1"

    if [[ ! "$name" =~ ^[A-Za-z0-9_-]{1,32}$ ]]; then
        echo "❌ Invalid client name (allowed: A-Z a-z 0-9 _ - ; 1 to 32 characters)"
        exit 1
    fi

    # Avoid clashing with server files in ${WG_CONF_DIR}
    case "$name" in
        "$WG_INTERFACE"|server|backups)
            echo "❌ Client name '$name' is reserved"
            exit 1
            ;;
    esac
}

# --------------------------
# Serialize mutating operations
# --------------------------
acquire_lock() {
    exec 9>"$LOCK_FILE"
    if ! flock -w 30 9; then
        echo "❌ Another wg-clients.sh instance is running"
        exit 1
    fi
}

# --------------------------
# Check if client exists
# --------------------------
client_exists() {
    grep -qxF "### CLIENT $1" "$SERVER_CONF"
}

# --------------------------
# Extract IPv4 host octets used in config (only from the IPv4 subnet)
# --------------------------
used_ips_from_conf() {
    local re="${PREFIX4//./\\.}"
    { grep -E '^[[:space:]]*AllowedIPs' "$SERVER_CONF" || true; } \
        | { grep -oE "${re}[0-9]{1,3}" || true; } \
        | sed "s/^${re}//"
}

# --------------------------
# Extract IPv4 host octets from live WG state
# --------------------------
used_ips_from_runtime() {
    local re="${PREFIX4//./\\.}"
    { wg show "$WG_INTERFACE" allowed-ips 2>/dev/null || true; } \
        | { grep -oE "${re}[0-9]{1,3}" || true; } \
        | sed "s/^${re}//"
}

# --------------------------
# Select first free IPv4
# --------------------------
find_next_ip() {
    local conf_ips live_ips all_used i
    conf_ips=$(used_ips_from_conf)
    live_ips=$(used_ips_from_runtime)
    all_used=$(printf '%s\n%s\n' "$conf_ips" "$live_ips" | sort -n | uniq)

    for i in $(seq 2 254); do
        if ! grep -qx "$i" <<<"$all_used"; then
            echo "$i"
            return
        fi
    done

    echo "ERROR"
}

# --------------------------
# Backup wg0.conf
# --------------------------
backup_conf() {
    local ts
    ts=$(date +"%Y%m%d-%H%M%S")
    mkdir -p "$BACKUP_DIR"
    BACKUP_FILE="${BACKUP_DIR}/${WG_INTERFACE}.conf.$ts"
    cp -p "$SERVER_CONF" "$BACKUP_FILE"
    echo "[+] Backup saved: ${BACKUP_FILE}"
}

restore_backup() {
    if [[ -n "$BACKUP_FILE" && -f "$BACKUP_FILE" ]]; then
        cp -p "$BACKUP_FILE" "$SERVER_CONF"
        echo "[!] ${SERVER_CONF} restored from ${BACKUP_FILE}"
    fi
}

# --------------------------
# Validate edited config and apply it
# (live via syncconf when the interface is up, restart otherwise).
# On failure the config is restored from the backup and 1 is returned.
# --------------------------
apply_changes() {
    if ! wg-quick strip "$WG_INTERFACE" >/dev/null 2>&1; then
        echo "❌ Edited config failed validation (wg-quick strip)"
        restore_backup
        return 1
    fi

    if wg show "$WG_INTERFACE" >/dev/null 2>&1; then
        echo "[+] Applying changes live (wg syncconf)..."
        if ! wg syncconf "$WG_INTERFACE" <(wg-quick strip "$WG_INTERFACE"); then
            echo "❌ wg syncconf failed"
            restore_backup
            return 1
        fi
    else
        echo "[+] Interface down, restarting WireGuard..."
        if ! systemctl restart "wg-quick@${WG_INTERFACE}"; then
            echo "❌ Failed to start WireGuard"
            restore_backup
            return 1
        fi
    fi
}

# --------------------------
# Add client
# --------------------------
add_client() {
    local name="$1"
    validate_name "$name"

    if [[ "$SERVER_PUBLIC_IP" == "EXTERNAL_IP_OR_DOMAIN" ]]; then
        echo "❌ SERVER_PUBLIC_IP is still the placeholder: edit it in this script first"
        exit 1
    fi

    acquire_lock
    echo "[+] Adding client: $name"

    if client_exists "$name"; then
        echo "❌ Client already exists"
        exit 1
    fi

    cd "$WG_CONF_DIR"

    # Never overwrite leftover/foreign files
    local f
    for f in "${name}.key" "${name}.pub" "${name}.psk" "${name}.conf"; do
        if [[ -e "$f" ]]; then
            echo "❌ ${WG_CONF_DIR}/${f} already exists, refusing to overwrite"
            exit 1
        fi
    done

    local next_ip
    next_ip=$(find_next_ip)
    if [[ "$next_ip" == "ERROR" ]]; then
        echo "❌ No available IPs"
        exit 1
    fi

    local addr4="${PREFIX4}${next_ip}"
    local addr6="${PREFIX6}${next_ip}"

    echo "[+] Assigned IPv4 $addr4 and IPv6 $addr6"

    backup_conf

    # Generate keys (umask 077 => files are created 0600)
    local privkey pubkey psk server_pubkey
    privkey=$(wg genkey)
    pubkey=$(printf '%s\n' "$privkey" | wg pubkey)
    psk=$(wg genpsk)
    server_pubkey=$(cat server.pub)

    printf '%s\n' "$privkey" > "${name}.key"
    printf '%s\n' "$pubkey" > "${name}.pub"
    printf '%s\n' "$psk" > "${name}.psk"
    chmod 600 "${name}.key" "${name}.pub" "${name}.psk"

    # Append peer
    {
        echo ""
        echo "### CLIENT ${name}"
        echo "[Peer]"
        echo "PublicKey = ${pubkey}"
        echo "PresharedKey = ${psk}"
        echo "AllowedIPs = ${addr4}/32, ${addr6}/128"
    } >> "$SERVER_CONF"

    # Create client config
    local client_conf="${name}.conf"
    {
        echo "[Interface]"
        echo "PrivateKey = ${privkey}"
        echo "Address = ${addr4}/32, ${addr6}/128"
        echo "DNS = ${DNS_SERVER}"
        echo ""
        echo "[Peer]"
        echo "PublicKey = ${server_pubkey}"
        echo "PresharedKey = ${psk}"
        echo "Endpoint = ${SERVER_PUBLIC_IP}:${SERVER_PORT}"
        echo "AllowedIPs = ${ALLOWED_IPS}"
        echo "PersistentKeepalive = 25"
    } > "$client_conf"
    chmod 600 "$client_conf"

    if ! apply_changes; then
        rm -f "${name}.key" "${name}.pub" "${name}.psk" "$client_conf"
        exit 1
    fi

    install -m 600 -o "$CLIENT_OWNER" -g "$CLIENT_OWNER" "$client_conf" "${CLIENT_DIR}/${client_conf}"

    echo "✅ Client $name added successfully!"
}

# --------------------------
# Remove client
# --------------------------
remove_client() {
    local name="$1"
    validate_name "$name"

    acquire_lock
    echo "[+] Removing client: $name"

    if ! client_exists "$name"; then
        echo "❌ Client does not exist"
        exit 1
    fi

    backup_conf

    sed -i "/^### CLIENT ${name}\$/,/^[[:space:]]*AllowedIPs/d" "$SERVER_CONF"

    if ! apply_changes; then
        exit 1
    fi

    cd "$WG_CONF_DIR"
    rm -f "${name}.key" "${name}.pub" "${name}.psk" "${name}.conf"
    rm -f "${CLIENT_DIR}/${name}.conf"

    echo "🗑️ Client $name removed."
}

# --------------------------
# List clients
# --------------------------
list_clients() {
    echo "📜 Existing clients"
    echo "------------------------------------"

    local client ip
    while read -r client ip; do
        echo "• $client → ${ip:-?}"
    done < <(awk '
        /^### CLIENT[ \t]/ { name = $3; next }
        name != "" && /^[ \t]*AllowedIPs/ {
            ip = ""
            if (match($0, /[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/)) ip = substr($0, RSTART, RLENGTH)
            print name, ip
            name = ""
        }' "$SERVER_CONF" | tr -d '\r')

    echo "------------------------------------"
}

# --------------------------
# Main
# --------------------------
if [[ "$#" -lt 1 ]]; then
    print_help
fi

if [[ $EUID -ne 0 ]]; then
    echo "❌ This script must be run as root"
    exit 1
fi

ACTION="$1"

case "$ACTION" in
    add)
        [[ -n "${2:-}" ]] || print_help
        add_client "$2"
        ;;
    remove)
        [[ -n "${2:-}" ]] || print_help
        remove_client "$2"
        ;;
    list)
        list_clients
        ;;
    *)
        print_help
        ;;
esac
