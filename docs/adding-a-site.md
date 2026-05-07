# Adding a New Site

Step-by-step runbook for onboarding a new MikroTik spoke into the network.

## Prerequisites

- [ ] MikroTik router with RouterOS 7.x+ (Long-term or Stable)
- [ ] Public IP on the hub (spokes can be behind NAT)
- [ ] Assigned AS number (next available in 65001-65534 range)
- [ ] Assigned tunnel IPs (next available /30 for IPsec, next host in /24 for WireGuard)
- [ ] Pre-shared key generated: `openssl rand -base64 32`
- [ ] WireGuard key pair generated on the spoke

## Step 1 — Allocate Addressing

Update the addressing table in the main README:

```
| Site    | AS    | IPsec Tunnel     | WireGuard        | LAN Subnet     |
|---------|-------|------------------|------------------|----------------|
| New     | 650XX | 10.255.0.X/30    | 10.200.0.X/24    | 192.168.X.0/24 |
```

## Step 2 — Hub: Add IPsec Peer (strongSwan)

Edit `/etc/swanctl/conf.d/spoke-new.conf`:

```
connections {
    spoke-new {
        local_addrs  = [HUB_PUBLIC_IP]
        remote_addrs = %any

        local {
            auth = psk
            id   = [HUB_PUBLIC_IP]
        }
        remote {
            auth = psk
            id   = [SPOKE_PUBLIC_IP]
        }

        children {
            gre-new {
                local_ts  = dynamic[47]
                remote_ts = dynamic[47]
                mode      = transport
                esp_proposals = aes256gcm16-modp2048
            }
        }

        version   = 2
        proposals = aes256-sha384-modp2048
    }
}

secrets {
    ike-spoke-new {
        id   = [SPOKE_PUBLIC_IP]
        secret = "[PSK]"
    }
}
```

Reload strongSwan:
```bash
sudo swanctl --load-all
```

## Step 3 — Hub: Add GRE Interface

```bash
sudo ip tunnel add gre-new mode gre remote [SPOKE_PUBLIC_IP] local [HUB_PUBLIC_IP]
sudo ip addr add 10.255.0.X/30 dev gre-new
sudo ip link set gre-new up mtu 1400
```

Make persistent via `/etc/network/interfaces.d/gre-new` or a systemd-networkd config.

## Step 4 — Hub: Add WireGuard Peer

Add to `/etc/wireguard/wg0.conf`:

```ini
[Peer]
# Spoke New
PublicKey = [SPOKE_WG_PUBLIC_KEY]
AllowedIPs = 10.200.0.X/32, 192.168.X.0/24
```

Reload:
```bash
sudo wg syncconf wg0 <(wg-quick strip wg0)
```

## Step 5 — Hub: Add BGP Peer (BIRD)

Add to `/etc/bird/bird.conf`:

```
protocol bgp spoke_new {
    local as 65000;
    neighbor 10.255.0.X as 650XX;
    hold time 30;

    ipv4 {
        import filter {
            if net ~ [ 192.168.X.0/24 ] then accept;
            reject;
        };
        export filter {
            if net ~ [ 10.0.0.0/8{24,32} ] then accept;
            reject;
        };
    };
}
```

Reload:
```bash
sudo birdc configure
```

## Step 6 — Spoke: Apply MikroTik Configs

Apply the templates from `mikrotik/` in this order:

1. `spoke-ipsec.rsc` — IPsec IKEv2 + GRE tunnel
2. `spoke-wireguard.rsc` — WireGuard backup tunnel
3. `firewall-rules.rsc` — Firewall baseline
4. `bgp-peering.rsc` — BGP peer to hub

Replace all `[PLACEHOLDER]` values with the allocated addresses.

## Step 7 — Verify

```bash
# Hub: Check IPsec SA
sudo swanctl --list-sas

# Hub: Check GRE tunnel
ping -c 3 10.255.0.X

# Hub: Check WireGuard
sudo wg show wg0

# Hub: Check BGP
sudo birdc show protocols all spoke_new
sudo birdc show route protocol spoke_new
```

On MikroTik:
```
/ip/ipsec/active-peers print
/interface/gre print
/interface/wireguard/peers print
/routing/bgp/session print
```

## Step 8 — Test Failover

1. Disable the GRE interface on the spoke
2. Watch BGP converge to WireGuard (check MED values)
3. Re-enable GRE — traffic should shift back

## Rollback

If anything goes wrong, remove in reverse order:
1. Spoke: remove BGP peer, firewall rules, WireGuard, IPsec config
2. Hub: remove BIRD peer, WireGuard peer, GRE interface, strongSwan connection
