# Multi-Site Network Architecture: A Hub-and-Spoke Design Using IPsec, WireGuard, and BGP over MikroTik and Linux

## Abstract

This document describes the design and implementation of a multi-site network connecting geographically distributed sites across three continents. The architecture uses a central Linux hub with MikroTik RouterOS spokes, employing GRE-over-IPsec as the primary transport and WireGuard as a secondary path. BGP provides dynamic routing with automatic failover between tunnel types. The work addresses real-world constraints including high-latency intercontinental links, NAT traversal requirements, and MikroTik-specific protocol limitations. All configurations are provided as deployable templates.

---

## 1. Problem Statement

### 1.1 Requirements

The objective is to interconnect multiple remote sites — each behind different ISPs, across different continents — into a single routed network. The design must satisfy the following:

- **Encrypted site-to-site tunnels** between all sites and a central hub
- **Dynamic routing** with automatic failover when a tunnel path degrades or fails
- **NAT traversal** — at least one spoke operates behind carrier-grade NAT
- **Interoperability** — MikroTik RouterOS 7.x at the edge, Debian Linux at the hub
- **Operational simplicity** — adding a new site should not require reconfiguring existing spokes
- **Resilience** — no single tunnel failure should cause a site to become unreachable

### 1.2 Constraints

| Constraint | Impact |
|------------|--------|
| Intercontinental latency (~150ms RTT) | Aggressive DPD timers cause false positives |
| ~2% packet loss on long-haul links | IPsec SA rekeying can fail under loss |
| MikroTik `ipsec-secret` shortcut forces IKEv1 | Cannot use the convenient GRE+IPsec one-liner |
| Heterogeneous platforms (RouterOS + Linux) | Proposal negotiation must be explicit and matched |
| Budget constraints | No dedicated MPLS or SD-WAN appliances |

### 1.3 Scope

This architecture covers Layer 3 connectivity between sites. It does not address LAN-side switching, DHCP, DNS, or application-layer services.

---

## 2. Architecture Overview

### 2.1 Topology

```mermaid
graph TB
    subgraph HUB["Hub — Debian Linux"]
        strongswan["strongSwan IKEv2<br/>Responder"]
        wg_hub["WireGuard"]
        bird["BIRD 2.x<br/>BGP Router"]
    end

    subgraph SPOKE_A["Spoke A — MikroTik"]
        ros_a["IKEv2 Initiator<br/>+ WireGuard<br/>+ eBGP Peer"]
    end

    subgraph SPOKE_B["Spoke B — MikroTik"]
        ros_b["IKEv2 Initiator<br/>+ WireGuard<br/>+ eBGP Peer"]
    end

    ros_a -- "GRE/IPsec (Primary)<br/>MED 100" --> strongswan
    ros_a -. "WireGuard (Backup)<br/>MED 200" .-> wg_hub
    ros_a -- "eBGP AS 65001 ↔ 65000" --> bird

    ros_b -- "GRE/IPsec (Primary)<br/>MED 100" --> strongswan
    ros_b -. "WireGuard (Backup)<br/>MED 200" .-> wg_hub
    ros_b -- "eBGP AS 65002 ↔ 65000" --> bird

    style HUB fill:#1a1a2e,stroke:#e94560,color:#fff
    style SPOKE_A fill:#16213e,stroke:#0f3460,color:#fff
    style SPOKE_B fill:#16213e,stroke:#0f3460,color:#fff
```

### 2.2 Protocol Stack

Each spoke-to-hub link uses two parallel tunnels and a routing protocol:

| Layer | Protocol | Role |
|-------|----------|------|
| Routing | eBGP (BIRD ↔ MikroTik) | Dynamic route exchange, path selection, failover |
| Tunnel (Primary) | GRE | Routable interface for BGP peering |
| Encryption (Primary) | IPsec IKEv2 + ESP (transport mode) | AES-256-GCM encryption of GRE packets |
| Tunnel (Backup) | WireGuard | Lightweight encrypted tunnel, warm standby |

### 2.3 Addressing Scheme

| Site | Role | Platform | AS | IPsec Tunnel | WireGuard | 
|------|------|----------|-----|-------------|-----------|
| Hub | Responder | Debian + strongSwan | 65000 | 10.255.0.1/30 | 10.200.0.1/24 |
| Spoke A | Initiator | MikroTik RouterOS | 65001 | 10.255.0.2/30 | 10.200.0.2/24 |
| Spoke B | Initiator | MikroTik RouterOS | 65002 | 10.255.0.6/30 | 10.200.0.3/24 |

> All addresses, AS numbers, and keys in this repository are examples.

---

## 3. Design Decisions and Rationale

### 3.1 IKEv2 Over IKEv1

The single most impactful decision in this architecture. IKEv1 was initially deployed and caused recurring tunnel instability.

| Criterion | IKEv1 | IKEv2 |
|-----------|-------|-------|
| SA establishment | 6 round trips (Main Mode) | 2 round trips |
| Rekeying | Both sides may initiate simultaneously | Only the original initiator rekeys |
| NAT traversal | Bolt-on extension (NAT-T) | Integrated into the protocol |
| Dead peer detection | Optional, inconsistent across vendors | Mandatory, standardized |

**The rekeying collision problem was the primary driver.** With IKEv1, both the MikroTik spoke and the strongSwan hub would attempt to rekey at similar intervals. On high-latency links, these rekey attempts would collide, causing the SA to tear down and re-establish — resulting in 10–30 second outages every 1–2 hours.

IKEv2 eliminates this by design: only the initiator (spoke) performs rekeying. The responder (hub) never initiates a rekey, preventing collisions entirely.

### 3.2 Manual IPsec Configuration (Rejecting the MikroTik Shortcut)

MikroTik RouterOS offers a convenient shortcut: adding `ipsec-secret=<PSK>` directly to a GRE interface. This was initially attractive but was rejected for four reasons:

1. **Forces IKEv1 Aggressive Mode** — The shortcut hardcodes IKEv1 with aggressive mode negotiation, bypassing all IKEv2 benefits documented in §3.1
2. **No cipher control** — The operator cannot specify encryption proposals, DH groups, or PFS settings; MikroTik selects them automatically
3. **Weak defaults** — Auto-negotiation may select outdated ciphers (3DES, SHA1, DH Group 2) depending on what the remote end offers
4. **Diagnostic opacity** — Failures in the automatic IPsec layer produce generic errors with no visibility into proposal mismatches

The accepted approach configures IPsec manually through four discrete objects in `/ip/ipsec/`: **profile** (IKE SA parameters), **proposal** (ESP parameters), **peer** (remote endpoint), and **policy** (traffic selector). This provides full cryptographic control and clear diagnostic output.

### 3.3 GRE + IPsec Transport Mode (Not IPsec Tunnel Mode)

IPsec tunnel mode encrypts and encapsulates traffic directly between two endpoints. While simpler, it lacks a routable network interface — meaning BGP, OSPF, and other routing protocols cannot bind to it.

GRE solves this by creating a point-to-point Layer 3 interface. IPsec is applied in **transport mode** to encrypt the GRE packets themselves (IP protocol 47). This provides:

- A routable interface for dynamic routing protocols
- A single point of MTU configuration
- Protocol-agnostic encapsulation (any L3 payload)

This is the standard enterprise pattern for site-to-site connectivity and is used by most service provider PE-CE designs.

### 3.4 MTU Selection: 1400 Bytes

The GRE tunnel MTU must account for all encapsulation overhead to prevent fragmentation:

```
Standard Ethernet MTU:       1500 bytes
− Outer IP header:             20 bytes
− GRE header:                   4 bytes
− ESP header (AES-256-GCM):   ~36 bytes  (SPI + Seq + IV + ICV)
− UDP encapsulation (NAT-T):    8 bytes  (when behind NAT)
                               ──────
Available for inner payload: ~1432 bytes
```

An MTU of 1400 provides a conservative margin that avoids fragmentation regardless of whether NAT-T is active. The ~7% overhead is negligible for the traffic patterns in this architecture (management, replication, monitoring). TCP MSS clamping is enabled on all tunnel interfaces to prevent path MTU discovery failures.

### 3.5 WireGuard as Secondary Path

WireGuard was not chosen as the primary tunnel protocol. Its role is specifically as a backup path and management channel.

| | IPsec/GRE (Primary) | WireGuard (Backup) |
|---|---------------------|-------------------|
| Overhead | ~68 bytes per packet | ~32 bytes per packet |
| Complexity | High (SA negotiation, rekeying, DPD) | Minimal (static key exchange) |
| Failure mode | Complex — rekey failures, proposal mismatches | Simple — endpoint unreachable |
| Operational cost | Requires careful proposal matching | Zero-configuration after key exchange |

WireGuard remains in a warm standby state at all times. BGP peers over both tunnel types with different MED values (§3.6), enabling automatic traffic migration when the IPsec path fails. WireGuard is also the preferred path for out-of-band management when IPsec is being reconfigured.

### 3.6 BGP and Failover Strategy

eBGP was selected over static routing for three reasons:

1. **Automatic failover** — When a tunnel interface drops, BGP withdraws routes within the hold timer window
2. **Scalability** — Adding a new spoke requires no changes on existing spokes
3. **Path control** — MED attributes allow deterministic primary/backup selection

**AS assignment:** Each site receives a private AS number (65000–65534). The hub is AS 65000. Spokes are assigned sequentially (65001, 65002, ...).

**Path preference:** Routes learned via the GRE/IPsec tunnel are assigned MED 100; routes via WireGuard receive MED 200. BGP selects the lower MED, preferring IPsec. When the GRE interface goes down, BGP converges to the WireGuard path.

**Timers:** The default BGP hold time of 90 seconds was reduced to 30 seconds with a 10-second keepalive. This provides failover within approximately 30 seconds. BFD can reduce this further to sub-second detection.

---

## 4. Issues Encountered

### 4.1 IKEv1 Rekeying Collisions

**Symptom:** Tunnel flaps every 1–2 hours on high-latency links (~150ms RTT). The IPsec SA tears down and re-establishes after 10–30 seconds.

**Root cause:** IKEv1 allows both sides to initiate rekeying. With similar lifetime configurations, both the MikroTik and strongSwan attempt to rekey within the same window. On high-latency links, the cross-in-flight rekey messages create a race condition that results in SA deletion.

**Resolution:** Migration to IKEv2 (§3.1). Rekeying collisions ceased immediately. Uptime on the tunnel increased from ~98% to >99.9%.

### 4.2 MikroTik Auto-Negotiation Selecting Weak Ciphers

**Symptom:** After an initial deployment using the `ipsec-secret` shortcut, inspection revealed the negotiated SA was using AES-128-CBC with SHA1 and DH Group 2 (1024-bit MODP) — all below current best practice.

**Root cause:** MikroTik's auto-negotiation accepts the weakest common proposal. The strongSwan side had permissive defaults.

**Resolution:** Manual IPsec configuration with explicit proposals specifying AES-256-GCM, SHA-384, and MODP-2048 (§3.2). Both sides now reject any proposal that doesn't match.

### 4.3 GRE Tunnel Up But No Traffic (Policy Mismatch)

**Symptom:** After configuring IPsec manually, the GRE interface showed UP/running, and the IPsec SA was established, but no traffic traversed the tunnel.

**Root cause:** The IPsec policy was configured with `protocol=all` instead of `protocol=47` (GRE). This caused the policy to match all traffic between the two public IPs, but the ESP encapsulation was applied incorrectly for GRE-in-transport-mode.

**Resolution:** Changed the IPsec policy to explicitly match protocol 47 (GRE) with transport mode. Traffic flowed immediately.

### 4.4 TCP Stalls Over Tunnel (Path MTU Black Hole)

**Symptom:** SSH sessions and small transfers worked fine. Large file transfers (SCP, rsync) stalled after the initial handshake.

**Root cause:** The GRE tunnel MTU was set to the default 1476, which exceeded the available payload after IPsec encapsulation. Intermediate routers were silently dropping oversized packets (ICMP "Fragmentation Needed" messages were blocked by an upstream firewall).

**Resolution:** Reduced GRE MTU to 1400 and enabled TCP MSS clamping on both ingress and egress of all tunnel interfaces (§3.4).

### 4.5 BGP Session Stuck in "Connect" State

**Symptom:** After deploying BGP, sessions remained in "Connect" or "Active" state and never reached "Established."

**Root cause:** The MikroTik firewall's input chain was dropping TCP 179 (BGP) because the tunnel interfaces were not explicitly permitted.

**Resolution:** Added firewall rules to accept TCP 179 on both `gre-hub` and `wg-hub` interfaces. BGP sessions established within seconds.

---

## 5. Results

The final architecture achieves the following:

| Metric | Value |
|--------|-------|
| Tunnel availability (IPsec primary) | >99.9% since IKEv2 migration |
| Failover time (IPsec → WireGuard) | ~30 seconds (BGP hold timer) |
| Recovery time (WireGuard → IPsec) | ~30 seconds (BGP reconvergence) |
| Encryption (ESP) | AES-256-GCM (128-bit ICV) with MODP-2048 PFS |
| Encryption (IKE) | AES-256-CBC with SHA-384 PRF and MODP-2048 |
| New site onboarding | ~30 minutes (documented runbook) |
| Ongoing maintenance | Zero-touch — BGP handles routing changes |

---

## 6. Conclusions

A reliable multi-site network does not require expensive SD-WAN appliances or MPLS circuits. The combination of GRE-over-IPsec, WireGuard, and BGP — running on commodity MikroTik routers and a single Debian server — provides enterprise-grade encrypted connectivity with automatic failover.

The critical lessons learned:

1. **IKEv2 is non-negotiable** for MikroTik-to-Linux IPsec — IKEv1 rekeying collisions are a fundamental protocol flaw that cannot be worked around with timer tuning
2. **Avoid MikroTik shortcuts** — The `ipsec-secret` GRE parameter trades visibility and security for convenience; the cost is too high
3. **MTU must be conservative** — Fragmentation issues manifest as silent failures that are difficult to diagnose; 1400 bytes eliminates the class of problem entirely
4. **Dual-tunnel with BGP** is simpler than it appears — two tunnel interfaces and two BGP peers per spoke, with MED-based path selection, provides production-grade redundancy

---

## Appendix: Repository Structure

```
multi-site-network/
├── README.md                       ← This document
├── docs/
│   ├── adding-a-site.md            # Operational runbook: onboarding a new spoke
│   └── troubleshooting.md          # Diagnostic procedures for common failures
├── mikrotik/
│   ├── spoke-ipsec.rsc             # IKEv2 + GRE spoke configuration template
│   ├── spoke-wireguard.rsc         # WireGuard backup tunnel template
│   ├── firewall-rules.rsc          # Default-deny firewall baseline
│   └── bgp-peering.rsc            # eBGP dual-peer template with route filters
└── linux/
    ├── hub-ipsec.conf              # strongSwan swanctl IKEv2 responder config
    └── hub-wireguard.conf          # WireGuard hub with forwarding rules
```

## Requirements

- MikroTik RouterOS 7.x+ (Long-term or Stable channel)
- Debian 12+ with strongSwan 5.9+ and WireGuard
- BIRD 2.x for BGP (hub)
- Public IP on the hub; spokes may be behind NAT
