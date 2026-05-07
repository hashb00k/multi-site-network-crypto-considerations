# ──────────────────────────────────────────────────────────────
# MikroTik Spoke — Firewall Baseline
# RouterOS 7.x+
#
# Default-deny policy for input and forward chains.
# Replace [PLACEHOLDER] values before applying.
# Apply AFTER tunnel configs (spoke-ipsec.rsc, spoke-wireguard.rsc).
# ──────────────────────────────────────────────────────────────

# ── Variables ────────────────────────────────────────────────
# [WAN_INTERFACE]      — WAN-facing interface (e.g. ether1)
# [LAN_INTERFACE]      — LAN-facing interface (e.g. bridge-lan)
# [MGMT_SOURCE]        — Allowed management source (e.g. 192.168.1.0/24)
# [HUB_PUBLIC_IP]      — Hub's public IP (for IPsec)
# [WG_LISTEN_PORT]     — WireGuard listen port (e.g. 51820)

# ── Input Chain (traffic TO this router) ─────────────────────

/ip/firewall/filter

# Accept established/related
add chain=input \
    connection-state=established,related \
    action=accept \
    comment="Accept established/related"

# Drop invalid
add chain=input \
    connection-state=invalid \
    action=drop \
    comment="Drop invalid"

# Accept ICMP (rate-limited)
add chain=input \
    protocol=icmp \
    limit=10,5:packet \
    action=accept \
    comment="Accept ICMP (rate-limited)"

# Accept IKE (UDP 500, 4500) from hub only
add chain=input \
    protocol=udp \
    src-address=[HUB_PUBLIC_IP] \
    dst-port=500,4500 \
    in-interface=[WAN_INTERFACE] \
    action=accept \
    comment="Accept IKE from hub"

# Accept ESP from hub only
add chain=input \
    protocol=ipsec-esp \
    src-address=[HUB_PUBLIC_IP] \
    in-interface=[WAN_INTERFACE] \
    action=accept \
    comment="Accept ESP from hub"

# Accept WireGuard (UDP)
add chain=input \
    protocol=udp \
    dst-port=[WG_LISTEN_PORT] \
    in-interface=[WAN_INTERFACE] \
    action=accept \
    comment="Accept WireGuard"

# Accept BGP from tunnel peers only
add chain=input \
    protocol=tcp \
    dst-port=179 \
    in-interface=gre-hub \
    action=accept \
    comment="Accept BGP via GRE"

add chain=input \
    protocol=tcp \
    dst-port=179 \
    in-interface=wg-hub \
    action=accept \
    comment="Accept BGP via WG"

# Accept management from trusted source only
add chain=input \
    protocol=tcp \
    src-address=[MGMT_SOURCE] \
    dst-port=22 \
    action=accept \
    comment="Accept SSH from mgmt"

# Accept from LAN
add chain=input \
    in-interface=[LAN_INTERFACE] \
    action=accept \
    comment="Accept from LAN"

# Drop everything else
add chain=input \
    action=drop \
    comment="Default deny — input"

# ── Forward Chain (traffic THROUGH this router) ──────────────

# Accept established/related
add chain=forward \
    connection-state=established,related \
    action=accept \
    comment="Accept established/related"

# Drop invalid
add chain=forward \
    connection-state=invalid \
    action=drop \
    comment="Drop invalid"

# Accept LAN to tunnels
add chain=forward \
    in-interface=[LAN_INTERFACE] \
    out-interface=gre-hub \
    action=accept \
    comment="LAN → GRE"

add chain=forward \
    in-interface=[LAN_INTERFACE] \
    out-interface=wg-hub \
    action=accept \
    comment="LAN → WG"

# Accept tunnels to LAN
add chain=forward \
    in-interface=gre-hub \
    out-interface=[LAN_INTERFACE] \
    action=accept \
    comment="GRE → LAN"

add chain=forward \
    in-interface=wg-hub \
    out-interface=[LAN_INTERFACE] \
    action=accept \
    comment="WG → LAN"

# Drop everything else
add chain=forward \
    action=drop \
    comment="Default deny — forward"
