# Setup

Building it from nothing. If you are migrating off an existing VPN, read
[`cutover.md`](cutover.md) as well — the order matters more than any single step.

## What you need first

- A domain on Cloudflare (any plan, including free).
- Cloudflare Zero Trust enabled on the account, with a team name. The free tier covers
  everything here for a small team.
- A machine to serve from. No inbound ports required — that is the point.
- A reverse proxy that can do DNS-01 certificates. Caddy with the `caddy-dns/cloudflare`
  module is used in the examples; the distribution package usually does **not** include
  that module, so fetch a build that does.

## 1. The tunnel

```bash
cloudflared tunnel login          # once, on a machine with a browser
cloudflared tunnel create edge-connector
```

This writes a credentials JSON. Put it and the config file where the service can read
them, and **do not leave `cert.pem` on the server** — see [`SECURITY.md`](../SECURITY.md).

Use [`examples/cloudflared-config.yml`](../examples/cloudflared-config.yml) as the config.
Validate before starting:

```bash
cloudflared --config /etc/cloudflared/config.yml tunnel ingress validate
```

Run it as a system service so it survives reboots. Whatever you do, do not put the tunnel
**token** in the service definition — those files are world-readable.

## 2. The private address

```bash
# macOS
sudo ifconfig lo0 alias 192.0.2.1 netmask 255.255.255.255
# Linux
sudo ip addr add 192.0.2.1/32 dev lo
```

This does not persist. Put it in the proxy's launcher script so the two cannot get out of
order — [`examples/proxy-launcher.sh`](../examples/proxy-launcher.sh) shows why that is
better than a second service unit.

**Do not substitute a "nicer" address here.** `192.0.2.0/24` is chosen precisely because
WARP excludes it from nothing. See [`decisions.md`](decisions.md#why-a-documentation-range).

## 3. The route

Add `192.0.2.1/32` to the account's private routing table, pointing at your tunnel.

For a **remotely-managed** tunnel: Zero Trust → Networks → Tunnels → your tunnel →
Private Network.

For a **locally-managed** tunnel the dashboard refuses and the CLI wants a credential you
should not have on that host. Use a scoped API token —
[`troubleshooting.md`](troubleshooting.md#adding-a-private-route) has the exact call.

## 4. The reverse proxy

Use [`examples/Caddyfile`](../examples/Caddyfile). The important parts:

- private vhosts `bind 192.0.2.1` and get `tls { dns cloudflare ... }`
- public vhosts `bind 127.0.0.1` on a single port that the tunnel forwards to
- anything reachable from the internet gets a gate that 404s uncredentialed requests

Reload rather than restart when you change it. Caddy validates and swaps atomically, so a
bad config leaves the running one untouched:

```bash
caddy reload --config /etc/proxy/Caddyfile --adapter caddyfile
```

## 5. DNS

| Name | Type | Value | Proxy |
|---|---|---|---|
| `app`, `metrics`, `internal` | `A` | `192.0.2.1` | **DNS only** (grey) |
| `api`, `logs`, `ssh` | `CNAME` | `<TUNNEL_ID>.cfargotunnel.com` | **Proxied** (orange) |

The private names are public records pointing at an address nobody outside your tunnel can
route to. That is not a leak of anything useful, and it is what lets any resolver — and
DNS-01 — work without special configuration.

## 6. The client

Install WARP, then **Preferences → Account → Login with Cloudflare Zero Trust**, and enter
your team name. Check the app actually shows the team; consumer WARP looks identical when
connected and has none of your routes.

**Split Tunnel needs no change** if you used `192.0.2.1`. That is the entire reason for
the address.

Service mode must be **Gateway with WARP**. The DNS-only and proxy modes do not carry IP
traffic, so private routing silently does nothing.

## 7. Machine clients

For anything that cannot run WARP:

1. Zero Trust → Access → Service Auth → create a token. **The secret is shown once.**
2. Zero Trust → Access → Applications → Self-hosted, on the public hostname. One policy,
   action **Service Auth**, including that token. Delete any permissive Allow policy the
   wizard adds, or the gate does nothing.
3. Configure the client to send `CF-Access-Client-Id` and `CF-Access-Client-Secret` —
   [`examples/log-shipper-client.yml`](../examples/log-shipper-client.yml).

## Verifying

Work outward, so a failure tells you where it is:

```bash
# 1. On the server — does the proxy answer on the private address at all?
curl -sI http://192.0.2.1:9000/

# 2. On the server — TLS and vhost matching, bypassing DNS.
curl -sI --resolve app.example.com:443:192.0.2.1 https://app.example.com/

# 3. On a WARP client — pure routing, no DNS, no TLS, no SNI.
curl -sI http://192.0.2.1:9000/

# 4. On a WARP client — the real thing.
curl -sI https://app.example.com/
```

Step 3 is the one that matters. If it works, WARP is delivering traffic and anything still
broken is name resolution or vhost configuration, not the tunnel.
