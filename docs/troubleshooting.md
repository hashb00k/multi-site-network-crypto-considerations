# Troubleshooting

Common issues and their resolutions across the multi-site network.

## IPsec / IKEv2

### SA Fails to Establish

**Symptoms:** No active peers in `/ip/ipsec/active-peers`, strongSwan logs show `NO_PROPOSAL_CHOSEN`

**Cause:** Mismatched proposals between initiator and responder.

**Fix:**
```
# Check what the spoke is offering
/ip/ipsec/proposal print

# Must match the hub's esp_proposals in swanctl.conf
# Recommended: aes256gcm16-modp2048
```

### Rekeying Flaps

**Symptoms:** Tunnel drops every ~1h (default rekey lifetime), then re-establishes.

**Cause:** Both sides attempting to rekey simultaneously (IKEv1 behavior) or mismatched lifetimes.

**Fix:** Ensure IKEv2 is in use and the MikroTik is the initiator:
```
/ip/ipsec/peer print
# Verify: exchange=ikev2, passive=no (initiator)

# On hub (swanctl.conf): the connection should NOT have
# aggressive=yes or version=1
```

### NAT Traversal Issues

**Symptoms:** SA establishes but GRE traffic doesn't flow. ESP packets are dropped.

**Cause:** An upstream NAT device is blocking ESP (protocol 50). NAT-T must encapsulate ESP in UDP/4500.

**Fix:**
```
# MikroTik: Ensure NAT-T is enabled
/ip/ipsec/profile print
# nat-traversal should be "yes"

# Hub: Check if UDP/4500 is open
sudo ss -ulnp | grep 4500
```

## GRE Tunnel

### Tunnel Up But No Traffic

**Symptoms:** GRE interface is UP, IPsec SA exists, but pings across the tunnel fail.

**Cause:** IPsec policy doesn't match GRE traffic (protocol 47).

**Fix:**
```
# MikroTik: Check IPsec policy
/ip/ipsec/policy print
# Should have: protocol=47 (GRE), src-address and dst-address
# matching the public IPs of the tunnel endpoints

# Hub: Check strongSwan child SA
sudo swanctl --list-sas
# local_ts and remote_ts should show dynamic[47]
```

### Fragmentation / Path MTU Issues

**Symptoms:** Small packets work (ping), but large transfers stall. SSH works, SCP hangs.

**Cause:** MTU too high, causing silent drops at an intermediate hop.

**Fix:**
```
# MikroTik: Set GRE MTU and enable MSS clamping
/interface/gre set [find name=gre-hub] mtu=1400
/ip/firewall/mangle add chain=forward protocol=tcp \
    tcp-flags=syn in-interface=gre-hub \
    action=change-mss new-mss=clamp-to-pmtu

# Test with DF bit set
ping 10.255.0.1 size=1372 do-not-fragment
```

## WireGuard

### Peer Shows No Handshake

**Symptoms:** `latest handshake` is blank or very old.

**Cause:** Incorrect public key, wrong endpoint, or UDP port blocked.

**Fix:**
```
# MikroTik: Verify peer config
/interface/wireguard/peers print detail
# Check: public-key matches hub's actual public key
# Check: endpoint-address and endpoint-port are correct

# Hub: Check listening
sudo wg show wg0
# Verify the spoke's public key is listed
# Check: allowed-ips includes the spoke's tunnel and LAN subnets
```

### WireGuard Up But No Routing

**Symptoms:** WireGuard handshake is recent, tunnel IPs ping fine, but LAN-to-LAN traffic doesn't route.

**Cause:** `AllowedIPs` on the hub doesn't include the spoke's LAN subnet, or BGP hasn't converged.

**Fix:**
```
# Hub: Check AllowedIPs includes the LAN
sudo wg show wg0
# AllowedIPs should include both 10.200.0.X/32 AND 192.168.X.0/24

# Check BGP learned routes
sudo birdc show route protocol spoke_X
```

## BGP

### Session Stuck in "Connect" / "Active"

**Symptoms:** BGP session never reaches "Established". `show protocols` shows Connect or Active.

**Cause:** TCP 179 blocked by firewall, wrong neighbor IP, or wrong AS number.

**Fix:**
```
# MikroTik: Check BGP session
/routing/bgp/session print
# Verify: remote.address and remote.as are correct

# Hub: Check firewall
sudo iptables -L INPUT -n | grep 179
# Ensure TCP 179 is allowed from the spoke's tunnel IP

# Hub: Check BIRD
sudo birdc show protocols all spoke_X
```

### Routes Not Propagating

**Symptoms:** BGP session is Established but no routes are learned.

**Cause:** Export/import filters are too restrictive, or the spoke isn't advertising its LAN prefix.

**Fix:**
```
# MikroTik: Check what's being advertised
/routing/bgp/advertisements print

# Hub: Check BIRD import filter
sudo birdc show route import table spoke_X
```

## General Diagnostics

### Quick Health Check Script (MikroTik)

```routeros
# Run on any spoke to check all tunnel components
:put "=== IPsec ==="
/ip/ipsec/active-peers print brief
:put "=== GRE ==="
/interface/gre print where running
:put "=== WireGuard ==="
/interface/wireguard/peers print brief
:put "=== BGP ==="
/routing/bgp/session print brief
:put "=== Routes via tunnels ==="
/ip/route print where gateway~"gre|wireguard"
```
