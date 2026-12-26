# Bbox (Bouygues Telecom) network inventory

Current operational snapshot of the Bouygues Bbox `Fast5330b-r1` in front of
the homelab, as of 2026-12-26. Read this before changing a NAT rule, a
firewall rule, or the DHCP settings.

## Identity

| Field | Value |
| --- | --- |
| Model | Fast5330b-r1 |
| Vendor | Sagemcom |
| Admin (LAN) | `https://mabbox.bytel.fr` |
| Admin (remote) | None |

The serial number and the firmware version are not recorded here. This
repository is public. The serial number identifies the subscriber line, and
the firmware version helps an attacker match known vulnerabilities. Keep
both values in local notes.

## WAN

| Field | Value |
| --- | --- |
| Access | FTTH, ONT, 1000 Mbps |
| IPv4 | 176.142.86.141/32 |
| IPv4 gateway | 176.142.64.1 |
| IPv4 DNS | 194.158.122.10, 194.158.122.15 |
| MTU | 1500 |
| IPv6 WAN | 2001:861:8b91:662f::1 |
| IPv6 prefix | 2001:861:8b91:6620::/60 (validity about 1h22) |
| IPv6 DNS | 2001:860:b0ff:1::1, 2001:860:b0ff:1::2 |

The IPv6 prefix is dynamic. The public ingress address
`2001:861:8b91:6620::1000` and the IPv6 firewall rule that points to it depend
on the current prefix. A prefix change breaks both until they are updated.

## Security settings

| Setting | State |
| --- | --- |
| Remote administration | Off |
| Proxy WOL | Off |
| IPv4 firewall | On; no rules, default deny for unsolicited inbound |
| Ping from Internet | Off |
| IPv6 firewall | Normal |
| IPv6 rule "Ingress Traefik vers nuci7-gen11" | TCP 80,443 to 2001:861:8b91:6620::1000, enabled |
| DMZ | Off; no active target |
| UPnP | On; see UPnP mappings |
| Bbox Wi-Fi | Off; the OpenWrt AP provides Wi-Fi |
| USB / DLNA / SMB | Off |
| DynDNS | No rule |
| Automatic backup | On, last 2026-12-05 16:10, stored in the Bouygues network |
| Local backup | None |

### Admin access

The Bbox answers on the LAN only. The LAN admin redirects to
`https://mabbox.bytel.fr`. The OpenWrt AP resolves that name to
`192.168.1.254` with the local DNS record
`list address '/mabbox.bytel.fr/192.168.1.254'` in `openwrt-ap/config/dhcp`.

## IPv4 port forwarding

NAT/PAT is on. Three TCP rules forward IPv4 traffic to `nuc-i7-gen11`
(`192.168.1.126`), the public ingress host:

| Rule | Protocol | External port | Internal IP | Internal port |
| --- | --- | --- | --- | --- |
| HTTP | TCP | 80 | 192.168.1.126 | 80 |
| HTTPS | TCP | 443 | 192.168.1.126 | 443 |
| SMTP | TCP | 25 | 192.168.1.126 | 25 |

The NAT rules are a manual step: the Bbox has no API or IaC interface.
Traefik listens on `192.168.1.126:80` and `192.168.1.126:443` through the
`web4` and `websecure4` entrypoints (see
[`traefik-public.md`](traefik-public.md)). Maddy receives mail on
`192.168.1.126:25` (see [`apps/maddy/README.md`](../../apps/maddy/README.md)).

## DHCP

| Setting | State |
| --- | --- |
| Bbox DHCPv4 | Off |
| Bbox DHCP pool | 192.168.1.1 to 192.168.1.200 (inactive) |
| Bbox lease | 1440 minutes |
| Bbox DHCP option 6 | 192.168.1.254 |
| Bbox static IPv4 reservation | None |
| Bbox DHCPv6 announcement | Off |
| Bbox prefix delegation | None |

The OpenWrt AP is the DHCP and DNS server for the LAN. Its pool is
`192.168.1.50` to `192.168.1.249`.

The AP reserves the public ingress address with a static lease:

| Host | MAC | IPv4 |
| --- | --- | --- |
| nuc-i7-gen11 | 1c:69:7a:ad:d6:e2 | 192.168.1.126 |

The lease appears in the AP's `/tmp/dhcp.leases`.

## UPnP mappings

UPnP mappings are temporary and refresh automatically. Snapshot on 2026-12-15:

| Service | Device | External port | Internal port | Expires |
| --- | --- | --- | --- | --- |
| iroh-portmap | 192.168.1.138 (4e:8c:e1:4b:cf:e7, unknown) | UDP 45101 | UDP 47818 | 2026-12-15 11:53 |
| iroh-portmap | 192.168.1.168 (ea:16:47:e9:bf:f7, Fairphone-5-5G) | UDP 36654 | UDP 47818 | 2026-12-15 13:04 |
| NetBird | 192.168.1.108 (36:6d:35:ca:75:6f, t14s) | UDP 46308 | UDP 51820 | 2026-12-15 13:11 |

`iroh-portmap` is the UPnP mapper of [iroh](https://iroh.computer/), a Rust
peer-to-peer library. An application using iroh asks the Bbox for a temporary
UDP mapping to get a direct path instead of a relay. It is not a homelab
service.

Disabling UPnP removes these mappings. Test NetBird direct connections before
keeping it off.

## Devices

Selected active devices:

| Device | IPv4 | MAC | Notes |
| --- | --- | --- | --- |
| OpenWrt AP | 192.168.1.1 | 50:d2:f5:2d:5e:89 | Wi-Fi, DHCP, DNS |
| nuc-i7-gen11 | 192.168.1.126 | 1c:69:7a:ad:d6:e2 | Public ingress, IPv4 192.168.1.126, IPv6 ::1000, static lease |
| nuc-i3-gen5 | 192.168.1.59 | 94:c6:91:11:3c:9a | k3s worker |
| incus-server1 | 192.168.1.91 | 4c:e1:73:47:af:2f | USB Ethernet `enp0s13f0u1u2` |
| incus-server1 | 192.168.1.179 | 5e:da:c7:86:e0:9e | Wi-Fi `wlo1`, same host |
| Netgear GS308EP | 192.168.1.215 | 54:07:7d:2d:fa:a4 | Switch |
| TV decoder | 192.168.1.58 | d0:05:2a:c5:db:53 | Bouygues 4K |

The Bbox labels the incus-server1 Ethernet interface "EliteBook". That name is
wrong: the host is a TUXEDO InfinityFlex 14 Gen1. The Wi-Fi interface appears as
"Generic" with a randomized MAC. Both entries are the same machine.

## Alerts

The Bbox lists four duplicate-address alerts for `192.168.1.91` and
`192.168.1.179`, between the incus-server1 Ethernet and Wi-Fi interfaces. The
two interfaces share the same host and can receive the same address at
different times. No unknown device is involved.

To stop the alerts, add two static leases in `openwrt-ap/config/dhcp`:

- `4c:e1:73:47:af:2f` to `192.168.1.91`
- `5e:da:c7:86:e0:9e` to `192.168.1.179`

## Next steps

1. Decide whether UPnP stays on for NetBird.
2. Add the two incus-server1 static leases to stop the duplicate-address
   alerts.

## Changes applied

- 2026-12-12: Removed the old IPv4 NAT/PAT rules (`HTTP` 80 and `HTTPS` 443
  to `192.168.1.43`).
- 2026-12-12: Removed the old NUC-i3 static reservation (`94:c6:91:11:3c:9a`
  to `192.168.1.43`).
- 2026-12-12: Disabled remote administration on IPv4 and IPv6 port 4000.
- 2026-12-12: Added the static lease for `nuc-i7-gen11`
  (`1c:69:7a:ad:d6:e2` to `192.168.1.126`) in the OpenWrt AP.
- 2026-12-15: Added the local DNS record for `mabbox.bytel.fr` on the OpenWrt
  AP.
- 2026-12-15: Removed the disabled `SpamFilter` rule from the IPv4 and IPv6
  firewalls. The IPv4 firewall now has no rules; the IPv6 firewall keeps the
  Traefik ingress rule.
- 2026-12-15: Added two IPv4 NAT/PAT rules: TCP 80 (`HTTP`) and TCP 443
  (`HTTPS`) to `192.168.1.126`.
- 2026-12-26: Added one IPv4 NAT/PAT rule: TCP 25 (`SMTP`) to
  `192.168.1.126` for Maddy.
