# Warpgate relay

Warpgate runs **natively on the host** (SSH / HTTPS / database bastion). This stack
does **not** run Warpgate — it is a single `socat` relay container that makes the
host-native Warpgate joinable by Newt / Pangolin exactly like any containerised
service.

## Why a relay is needed

Newt discovers resources only from **Docker container labels**, and Newt is also the
component that *forwards* tunnel traffic to the target — so the target must be a
container Newt can reach by name on a shared network. A host-native process is neither.

A tempting shortcut is to bind Warpgate to a dedicated bridge's gateway (e.g.
`172.23.0.1`) and attach Newt to that bridge. **This does not work under rootless
Docker**: the bridge and its gateway live in the rootlesskit network namespace, not the
host's, so a host process cannot bind `172.23.0.1` (`Cannot assign requested address`).

Verified reachability on this host (rootless Docker):

| From a container, reach a host-native port via… | Works? |
| --- | --- |
| `host.docker.internal` / the bridge gateway (`172.17.0.1`) | ❌ no |
| the host's **real routable IP** | ✅ yes |

So the only workable design is: **Warpgate binds the host's routable IP**, and a relay
container on the Traefik network forwards to it. That relay carries the Pangolin labels,
so Newt auto-discovers it.

```
client ──► Traefik (TLS) ──► Pangolin tunnel ──► Newt ──► relay (socat) ──► host:Warpgate
                                                 └── both on traefik-proxy ──┘
```

## Setup

### 1. Configure Warpgate (on the host)

Bind the HTTP admin to the host's routable IP and trust the proxy headers so redirects,
cookies and CSRF work behind Traefik:

```yaml
# warpgate.yaml
http:
  listen: 0.0.0.0:8888          # or the specific routable IP
  external_host: warpgate.domain.tld
  trust_x_forwarded_headers: true
```

### 2. Firewall the raw port (recommended)

Because Warpgate must bind the routable (public) IP, its port is reachable from the
internet unless firewalled. Container → host traffic arrives with the host's **own** IP
as the source, so you can keep the port private while still reachable from the relay by
allowing only loopback and self. Example nftables rule (adapt to your ruleset):

```
# allow localhost and the host itself (the relay's traffic looks like this), drop the rest
tcp dport 8888 ip saddr { 127.0.0.1, <HOST_ROUTABLE_IP> } accept
tcp dport 8888 drop
```

### 3. Configure and start this stack

```bash
cp sample.env .env
# set HOST, TRAEFIK_NETWORK, and WARPGATE_HOST_IP (the host's routable IP):
#   ip -4 route get 1.1.1.1 | awk '{print $7; exit}'

docker compose up -d
```

Newt (on `traefik-proxy`) picks up the relay's labels, registers the `warpgate` resource
with Pangolin, and Traefik issues the certificate for `warpgate.$HOST`.

## Scope

Only the **HTTP(S) admin UI** is exposed through this path — `public-resources` is Traefik
L7 HTTP routing. Warpgate's SSH, MySQL and PostgreSQL targets are raw TCP and do **not**
go through these labels; expose them via Pangolin TCP resources (`client-resources`) or
directly on the host behind the firewall.
