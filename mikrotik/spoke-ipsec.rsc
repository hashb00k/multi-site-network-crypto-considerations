# ──────────────────────────────────────────────────────────────
# MikroTik Spoke — IKEv2 IPsec + GRE Tunnel
# RouterOS 7.x+
#
# Replace all [PLACEHOLDER] values before applying.
# Apply BEFORE firewall rules (firewall-rules.rsc).
# ──────────────────────────────────────────────────────────────

# ── Variables ────────────────────────────────────────────────
# [SPOKE_PUBLIC_IP]    — This router's WAN IP
# [HUB_PUBLIC_IP]      — Hub's public IP
# [PSK]                — Pre-shared key (openssl rand -base64 32)
# [TUNNEL_LOCAL_IP]    — Spoke's GRE tunnel IP  (e.g. 10.255.0.2)
# [TUNNEL_REMOTE_IP]   — Hub's GRE tunnel IP    (e.g. 10.255.0.1)
# [TUNNEL_SUBNET]      — Tunnel subnet mask      (e.g. /30)

# ── IPsec Profile ───────────────────────────────────────────
# Phase 1 (IKE SA) parameters
/ip/ipsec/profile
add name=ikev2-hub \
    hash-algorithm=sha384 \
    enc-algorithm=aes-256 \
    dh-group=modp2048 \
    nat-traversal=yes \
    dpd-interval=30s \
    dpd-maximum-failures=3

# ── IPsec Proposal ──────────────────────────────────────────
# Phase 2 (Child SA / ESP) parameters
/ip/ipsec/proposal
add name=esp-aes256gcm \
    auth-algorithms="" \
    enc-algorithms=aes-256-gcm \
    pfs-group=modp2048 \
    lifetime=8h

# ── IPsec Peer ──────────────────────────────────────────────
# IKEv2 connection to hub — this router is the INITIATOR
/ip/ipsec/peer
add name=hub \
    address=[HUB_PUBLIC_IP]/32 \
    profile=ikev2-hub \
    exchange-mode=ike2 \
    passive=no \
    send-initial-contact=yes

# ── IPsec Identity ──────────────────────────────────────────
/ip/ipsec/identity
add peer=hub \
    auth-method=pre-shared-key \
    secret="[PSK]" \
    my-id=address:[SPOKE_PUBLIC_IP] \
    remote-id=address:[HUB_PUBLIC_IP]

# ── IPsec Policy ────────────────────────────────────────────
# Match GRE traffic (protocol 47) between public IPs
/ip/ipsec/policy
add peer=hub \
    src-address=[SPOKE_PUBLIC_IP]/32 \
    dst-address=[HUB_PUBLIC_IP]/32 \
    protocol=47 \
    action=encrypt \
    level=require \
    ipsec-protocols=esp \
    proposal=esp-aes256gcm \
    tunnel=no

# ── GRE Interface ───────────────────────────────────────────
/interface/gre
add name=gre-hub \
    remote-address=[HUB_PUBLIC_IP] \
    local-address=[SPOKE_PUBLIC_IP] \
    mtu=1400 \
    keepalive=10s,3 \
    allow-fast-path=no \
    comment="GRE over IPsec to hub"

# ── Tunnel IP Address ───────────────────────────────────────
/ip/address
add address=[TUNNEL_LOCAL_IP][TUNNEL_SUBNET] \
    interface=gre-hub \
    comment="GRE tunnel to hub"

# ── MSS Clamping ────────────────────────────────────────────
# Prevent TCP fragmentation issues over the tunnel
/ip/firewall/mangle
add chain=forward \
    protocol=tcp \
    tcp-flags=syn \
    in-interface=gre-hub \
    action=change-mss \
    new-mss=clamp-to-pmtu \
    comment="Clamp MSS on GRE ingress"

add chain=forward \
    protocol=tcp \
    tcp-flags=syn \
    out-interface=gre-hub \
    action=change-mss \
    new-mss=clamp-to-pmtu \
    comment="Clamp MSS on GRE egress"
