# ──────────────────────────────────────────────────────────────
# MikroTik Spoke — WireGuard Backup Tunnel
# RouterOS 7.x+
#
# Replace all [PLACEHOLDER] values before applying.
# This is the BACKUP tunnel. Primary is IPsec/GRE.
# ──────────────────────────────────────────────────────────────

# ── Variables ────────────────────────────────────────────────
# [WG_PRIVATE_KEY]     — Spoke's WireGuard private key
# [HUB_WG_PUBLIC_KEY]  — Hub's WireGuard public key
# [HUB_PUBLIC_IP]      — Hub's public IP
# [WG_LISTEN_PORT]     — Local listen port (e.g. 51820)
# [HUB_WG_PORT]        — Hub's WireGuard port (e.g. 51820)
# [WG_LOCAL_IP]        — Spoke's WireGuard IP    (e.g. 10.200.0.2)
# [WG_SUBNET]          — WireGuard subnet mask    (e.g. /24)
# [HUB_LAN_SUBNETS]    — Hub's reachable subnets  (e.g. 10.200.0.0/24,192.168.0.0/24)

# ── WireGuard Interface ─────────────────────────────────────
/interface/wireguard
add name=wg-hub \
    listen-port=[WG_LISTEN_PORT] \
    private-key="[WG_PRIVATE_KEY]" \
    mtu=1420 \
    comment="WireGuard backup to hub"

# ── WireGuard Peer (Hub) ────────────────────────────────────
/interface/wireguard/peers
add interface=wg-hub \
    public-key="[HUB_WG_PUBLIC_KEY]" \
    endpoint-address=[HUB_PUBLIC_IP] \
    endpoint-port=[HUB_WG_PORT] \
    allowed-address=[HUB_LAN_SUBNETS] \
    persistent-keepalive=25s \
    comment="Hub peer"

# ── Tunnel IP Address ───────────────────────────────────────
/ip/address
add address=[WG_LOCAL_IP][WG_SUBNET] \
    interface=wg-hub \
    comment="WireGuard tunnel to hub"

# ── MSS Clamping ────────────────────────────────────────────
/ip/firewall/mangle
add chain=forward \
    protocol=tcp \
    tcp-flags=syn \
    in-interface=wg-hub \
    action=change-mss \
    new-mss=clamp-to-pmtu \
    comment="Clamp MSS on WG ingress"

add chain=forward \
    protocol=tcp \
    tcp-flags=syn \
    out-interface=wg-hub \
    action=change-mss \
    new-mss=clamp-to-pmtu \
    comment="Clamp MSS on WG egress"
