# Decisions

Why each choice, and what it costs. Skip this if it is working; read it before changing
something that looks arbitrary.

---

## Why a documentation range

`192.0.2.0/24` is TEST-NET-1 (RFC 5737), reserved for documentation and examples.

The first attempt used `10.88.0.1`, echoing an old OpenVPN server address. Nothing could
reach it, and **nothing said so**: the client showed Connected, the route was in the table,
the connector was healthy, and its log stayed empty. The setup looked correct from both
ends and simply did not work.

WARP's Split Tunnel defaults to **Exclude** mode, and the stock exclusion list contains
every RFC1918 range plus Tailscale's CGNAT range. There is no private address that works
untouched. The options were:

| Option | Cost |
|---|---|
| Carve `10.0.0.0/8` into ~24 CIDRs leaving one hole | A 24-entry list in a console, maintained forever, that fails quietly if one line is wrong |
| Switch the profile to Include mode | Changes which traffic Gateway inspects on *every* enrolled device, to fix one address |
| **Pick an address excluded by nothing** | One line, in a file under version control |

A documentation range can never be a real destination, so claiming it costs nothing. The
WARP profile stays at factory settings and the moving part lives in your repository.

`198.51.100.0/24` and `203.0.113.0/24` work identically if you need more than one.

**Verify before relying on it.** Read the exclusion list of the profile your device
actually uses and confirm no TEST-NET range appears — the defaults could change.

---

## Why bind two addresses during a migration

Every private vhost binds the old VPN address and the new one at the same time. The DNS
record becomes the only thing deciding which path is live.

That makes the cutover one record change and the rollback the same change backwards, with
no service restart in either direction and no window where neither path works. The
alternative — switch the bind and the DNS together — has a gap, and gaps on a remote
machine are how you lose access to the machine.

---

## Why the reverse proxy keeps its own gate on public hostnames

Cloudflare Access already rejects unauthenticated requests at the edge. The proxy checks
again anyway.

Access policies are edited in a console by humans. A policy deleted, a wizard's default
Allow left in place, an application accidentally scoped to the wrong hostname — any of
these silently removes the only lock. The proxy gate is in version control, reviewed like
code, and constrains the request further than Access does: only the one path that needs to
be reachable is, so even a fully bypassed Access policy does not expose an admin API.

It costs four lines.

---

## Why machine clients get a service token instead of a VPN client

WARP has clients for servers, and using one would have been the symmetric choice.

The sending host in this example runs production work. A VPN client there takes over its
DNS and routing — a large blast radius to accept in exchange for keeping one log stream
flowing. A service token is two request headers. It cannot break the host's networking, it
is revoked from a console, and it is scoped to one application.

The general rule: **people get the VPN client, machines get a token.**

---

## What the L4 proxy costs

Private routing is a layer-4 proxy. The connector terminates the client's connection and
opens its own to the origin, so every user arrives as the connector's address, where a
mesh VPN gave each device its own.

Access authenticates the person before any packet is forwarded, which is stronger than an
address ever was. But anything keyed on client IP degrades:

- per-user rate limits collapse into one bucket
- IP allowlists stop distinguishing users, and become "arrived through the tunnel"
- access logs record one source for everybody

Where identity matters, read it from the Access JWT. Where it does not, this is free.

---

## Why locally-managed tunnels, given the friction

A locally-managed tunnel keeps its ingress rules in a file you can review, diff, and roll
back. A remotely-managed one keeps them in a console, where a change has no author, no
reason, and no history.

The cost is real: the dashboard will not add private routes for it, and the CLI wants a
credential you should not put on a connector host. That is one API call, written down once
in [`troubleshooting.md`](troubleshooting.md#adding-a-private-route).

If you would rather have the console, invert this — but keep the ingress rules somewhere a
reviewer can see them.

---

## Why DNS-01, when the names are private

DNS-01 proves control of the domain by writing a TXT record, so it needs no inbound port
and does not care what the name resolves to. HTTP-01 would need the internet to reach the
host, which is exactly what this architecture prevents.

The result is real publicly-trusted certificates on services nobody outside can reach: no
warning pages, no private CA to distribute, no per-device trust store to maintain.

The trade-off is that certificate issuance publishes your hostnames to Certificate
Transparency logs. Treat every private hostname as public knowledge — it is. The names are
not the secret; the routing is.
