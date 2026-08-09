# Troubleshooting

Everything here was hit for real. They are ordered by how much time each one costs before
you work out what is happening.

---

## The first question: did the traffic arrive?

Before theorising, read the connector log while you make a request.

| What the log shows | What it means | Where to look next |
|---|---|---|
| **Nothing at all** | The packet never reached your machine | The client, or Cloudflare's routing table |
| `connection refused` | It arrived; nothing is listening | Your reverse proxy's binds |
| `dial tcp ... i/o timeout` | It arrived; something is filtering locally | Host firewall, wrong address on the interface |
| An HTTP status | It arrived and was served | Your application |

```
ERR failed to serve incoming request
    error="unable to dial tcp to origin 192.0.2.1:443: connect: connection refused"
    destAddr=192.0.2.1:443
```

**That error is good news.** It proves the whole path — client, edge, routing table,
tunnel — and narrows the problem to one host. An empty log is the hard case, because
nothing anywhere reports a packet that was quietly dropped at the source.

---

## Private routing does nothing, and nothing is logged

Almost always one of these four. In this order:

### 1. The address is inside WARP's default exclusions

Split Tunnel defaults to **Exclude** mode and the stock list contains `10.0.0.0/8`,
`172.16.0.0/12`, `192.168.0.0/16`, `169.254.0.0/16`, `100.64.0.0/10` and more. Traffic to
an address in any of those never enters the tunnel. Neither end logs it.

**Every private address range is excluded out of the box.** Use `192.0.2.1` (TEST-NET-1)
and the problem cannot occur — see [`decisions.md`](decisions.md#why-a-documentation-range).

### 2. You edited the wrong device profile

Split Tunnel and service mode are **per device profile**, not per team. A profile with a
match rule and a higher precedence wins over Default, so the setting you changed may not
be the one your device uses.

Read them back rather than trusting the console:

```bash
curl -s -H "Authorization: Bearer $TOKEN" \
  "https://api.cloudflare.com/client/v4/accounts/$ACCOUNT/devices/policies" \
  | jq -r '.result[] | "\(.name // "Default")  default=\(.default)  mode=\(.service_mode_v2.mode)  match=\(.match // "-")  precedence=\(.precedence // "-")"'
```

Then read that profile's actual exclusion list:

```bash
curl -s -H "Authorization: Bearer $TOKEN" \
  "https://api.cloudflare.com/client/v4/accounts/$ACCOUNT/devices/policy/$POLICY_ID/exclude" \
  | jq -r '.result[].address'
```

### 3. Service mode is not `warp`

`Gateway with DoH` filters DNS only. `Proxy mode` covers applications configured to use a
SOCKS proxy. Neither carries IP traffic, so private routes do nothing — while the client
shows **Connected** and looks entirely healthy.

The API above reports this as `service_mode_v2.mode`; it must be `warp`.

### 4. The device is on consumer WARP

Logged out of Zero Trust, the client connects happily and has none of your routes. The app
must show your team name.

---

## Adding a private route

A **locally-managed** tunnel — one whose ingress lives in a config file — cannot be given
routes from the dashboard, which says:

> This tunnel is locally managed. Routes are configured via the local configuration file
> and cannot be modified from the dashboard.

**That message is wrong.** Routes are not in the config file and cannot be put there. The
only route-shaped keys cloudflared accepts are `ipRules`, an unrelated ingress matcher, and
`warp-routing`, which holds nothing but timeouts. Check for yourself:

```bash
strings "$(command -v cloudflared)" | grep -oE 'yaml:"[a-zA-Z0-9_-]+"' | sort -u \
  | grep -iE 'route|network|warp|vnet|cidr'
```

The CLI can do it, but `cloudflared tunnel route ip add` authenticates with `cert.pem` —
account-wide authority over every zone and tunnel. A connector host should not hold that
(see [`SECURITY.md`](../SECURITY.md)), and `cloudflared tunnel login` would create it.

Use a scoped API token instead — permission **Account · Cloudflare Tunnel · Edit**:

```bash
TOKEN=$(cat /path/to/token)     # 0600 file, never a literal in a script
ACCOUNT=<ACCOUNT_ID>

# add
curl -s -X POST -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  "https://api.cloudflare.com/client/v4/accounts/$ACCOUNT/teamnet/routes" \
  --data '{"network":"192.0.2.1/32","tunnel_id":"<TUNNEL_ID>"}'

# read back
curl -s -H "Authorization: Bearer $TOKEN" \
  "https://api.cloudflare.com/client/v4/accounts/$ACCOUNT/teamnet/routes" \
  | jq -r '.result[] | "\(.network)  \(.tunnel_name)"'

# remove
curl -s -X DELETE -H "Authorization: Bearer $TOKEN" \
  "https://api.cloudflare.com/client/v4/accounts/$ACCOUNT/teamnet/routes/<ROUTE_ID>"
```

The connector needs no restart. Cloudflare pushes the table to it.

---

## One service refuses while the others work

The service has its own copy of the access model. Reverse proxies and applications written
for a VPN often carry an allowlist of the VPN's address range:

```
@offvpn not client_ip 10.8.0.0/24 100.64.0.0/10
respond @offvpn 403
```

A new transport is a new source address, and that list has never heard of it.

**Diagnostic that identifies it quickly:** compare the two paths and look at the response
*headers*, not just the status. Identical security headers with different status codes
means the same server answered and made a different decision — so it is a rule inside that
service, not a routing problem.

**Before migrating, grep every deployed repository for your old VPN range.** It is faster
than finding them one service at a time.

---

## Everyone shares one source IP now

Private routing is an L4 proxy: the connector terminates the client's connection and opens
its own to the origin. Every user therefore arrives as the connector's address.

This breaks anything keyed on client IP — per-user rate limits, allowlists, audit trails.
Rate limiting is the one that bites: all users land in one bucket, so one person's failed
logins can throttle everybody.

The fix is identity, not addresses: put an Access application in front of the hostname and
read the authenticated user from `Cf-Access-Jwt-Assertion`. Widening the CIDR in your
allowlist only makes the guard weaker without restoring what was lost.

---

## `caddy validate` fails but the config is fine

```
Error: ... provision dns.providers.cloudflare: API token '' appears invalid
```

`validate` provisions modules, which resolves `{env.CLOUDFLARE_API_TOKEN}` from **your**
shell — and the token lives with the service. The Caddyfile itself is fine.

`caddy adapt` checks syntax without provisioning, and `caddy reload` is safe regardless:
it validates against the running process and keeps the old config if the new one fails.

---

## Editing a bind-mounted config file breaks the mount

Bind-mounting a **single file** into a container and then editing it on the host allocates
a new inode. The mount still points at the old one, now unlinked.

Inside the container the file appears with a **link count of 0** and the old contents,
config reloads fail with "no such file or directory", and the service keeps serving what
it already parsed. Nothing is down and nothing warns you.

```bash
docker exec <container> ls -la /etc/app/    # second column 0 means unlinked
docker restart <container>                  # re-resolves the mount
```

Mount the **directory** instead if the file is edited often.

---

## Certificates

DNS-01 needs no inbound port and does not care that the name resolves to a private
address, so certificates keep renewing on a host nothing can reach. If issuance fails,
check the DNS API token's scope before anything else — it is almost never the network.
