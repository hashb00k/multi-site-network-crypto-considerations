# ──────────────────────────────────────────────────────────────
# MikroTik Spoke — BGP Peering
# RouterOS 7.x+
#
# Replace all [PLACEHOLDER] values before applying.
# Apply AFTER tunnel configs are up and verified.
# ──────────────────────────────────────────────────────────────

# ── Variables ────────────────────────────────────────────────
# [SPOKE_AS]           — This spoke's AS number   (e.g. 65001)
# [HUB_AS]             — Hub's AS number           (e.g. 65000)
# [SPOKE_ROUTER_ID]    — Router ID                 (e.g. 10.255.0.2)
# [HUB_GRE_IP]         — Hub's GRE tunnel IP       (e.g. 10.255.0.1)
# [HUB_WG_IP]          — Hub's WireGuard IP         (e.g. 10.200.0.1)
# [LOCAL_LAN]          — Spoke's LAN subnet         (e.g. 192.168.1.0/24)

# ── BGP Router Instance ─────────────────────────────────────
/routing/bgp/template
add name=default \
    as=[SPOKE_AS] \
    router-id=[SPOKE_ROUTER_ID]

# ── Route Filters ───────────────────────────────────────────
# Export: only advertise our own LAN subnet
# Import: accept private subnets from hub (other spokes' LANs)
/routing/filter/rule
add chain=bgp-out \
    rule="if (dst == [LOCAL_LAN]) { accept }" \
    comment="Advertise local LAN"

add chain=bgp-out \
    rule="reject" \
    comment="Deny everything else outbound"

add chain=bgp-in \
    rule="if (dst in 10.0.0.0/8 && dst-len >= 24 && dst-len <= 32) { accept }" \
    comment="Accept 10.0.0.0/8 subnets from hub"

add chain=bgp-in \
    rule="if (dst in 192.168.0.0/16 && dst-len >= 24 && dst-len <= 32) { accept }" \
    comment="Accept 192.168.0.0/16 subnets from hub"

add chain=bgp-in \
    rule="reject" \
    comment="Deny everything else inbound"

# ── BGP Peer: Hub via GRE (Primary — MED 100) ───────────────
# Lower MED = preferred path. GRE/IPsec is primary.
/routing/bgp/connection
add name=hub-gre \
    remote.address=[HUB_GRE_IP] \
    remote.as=[HUB_AS] \
    local.role=ebgp \
    templates=default \
    routing-table=main \
    multihop=no \
    hold-time=30s \
    keepalive-time=10s \
    output.filter-chain=bgp-out \
    output.default-originate=never \
    input.filter-chain=bgp-in \
    nexthop-choice=force-self \
    comment="eBGP to hub via GRE (primary)"

# ── BGP Peer: Hub via WireGuard (Backup — MED 200) ──────────
# Higher MED = backup path. Only used when GRE/IPsec is down.
/routing/bgp/connection
add name=hub-wg \
    remote.address=[HUB_WG_IP] \
    remote.as=[HUB_AS] \
    local.role=ebgp \
    templates=default \
    routing-table=main \
    multihop=no \
    hold-time=30s \
    keepalive-time=10s \
    output.filter-chain=bgp-out \
    output.default-originate=never \
    input.filter-chain=bgp-in \
    nexthop-choice=force-self \
    comment="eBGP to hub via WG (backup)"

# ── Path Preference ─────────────────────────────────────────
# BGP path selection uses the tunnel interface metric to determine
# preference. GRE routes are preferred because the GRE interface
# has a lower distance than WireGuard.
#
# Set interface distances to control path selection:
#   GRE:       distance = 1 (preferred)
#   WireGuard: distance = 2 (backup)
#
# Alternatively, the hub (BIRD) sets MED per neighbor:
#   GRE peers:       MED 100
#   WireGuard peers:  MED 200
#
# Both mechanisms work together — if only one is configured,
# the other still provides failover via BGP withdrawal when
# the tunnel interface goes down.
