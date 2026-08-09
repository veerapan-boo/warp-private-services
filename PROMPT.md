# Prompt

Copy the block below to an AI coding agent that has shell access to the machine you want to
serve from. It points the agent at this repository and tells it the things that are not
obvious from reading Cloudflare's documentation.

Fill in the four values at the top. Everything else the agent should discover for itself.

---

```text
I want my self-hosted services reachable from my own devices and from nowhere else,
using Cloudflare Tunnel plus the WARP client, with real TLS. This machine has no
inbound ports — it is behind NAT and I cannot forward anything.

Use https://github.com/OWNER/warp-private-services as the reference architecture.
Read its README.md, docs/setup.md, docs/decisions.md and SECURITY.md before you plan
anything. It is a worked example with the placeholders swapped out, not a framework —
adapt it, do not paste it.

My setup:
- Domain on Cloudflare: <DOMAIN>
- Zero Trust team name: <TEAM>
- Services to make private: <NAME → local port, one per line>
- Anything that pushes data in and cannot run a VPN client: <LIST, or "none">

Work in this order, and stop at each checkpoint to show me what you found:

1. Survey what exists. What reverse proxy is installed, is a tunnel already running,
   what is listening, is there an existing VPN, and how does each service get exposed
   today. Tell me before changing anything.

2. Plan the private path. The private address must be 192.0.2.1 (TEST-NET-1) unless you
   can show me it is excluded in my WARP profile. Do NOT pick a 10.x, 172.16.x or
   192.168.x address: WARP's Split Tunnel defaults to Exclude mode and its stock list
   contains every RFC1918 range plus 100.64.0.0/10, so traffic to those never enters the
   tunnel — and neither the client nor the connector logs anything when that happens.

3. Build it additively. If I already have a VPN, bind both the old address and the new
   one so the DNS record is the only switch and the rollback is one edit. Never leave me
   without a working path.

4. Verify outward, and show me the actual output at each step:
   a. proxy answers on the private address, on the server
   b. TLS and vhost matching via curl --resolve, on the server
   c. pure routing from a WARP client: curl http://192.0.2.1:<port>/ — no DNS, no TLS
   d. the real hostname
   Step (c) is the one that matters. Do not tell me it works until you have seen (c).

5. Only then change DNS.

Rules I care about:

- Never put a credential in a systemd unit or a launchd plist. Those files are
  world-readable. Read secrets from a 0600 file at start time.
- Do not run `cloudflared tunnel login` on this machine, and do not leave cert.pem here.
  It is account-wide authority a connector does not need. Use a scoped API token —
  Account · Cloudflare Tunnel · Edit — for route management. If a route cannot be added
  from the dashboard, that is expected for a locally-managed tunnel; the API is the way.
- Before displaying any file that might contain a secret, check its actual on-disk format
  and prove your redaction works. A regex written for `--token=X` does not match
  `--token X`, and the file prints in full.
- Anything reachable from the internet gets two independent checks: a Cloudflare Access
  policy at the edge AND a gate in the reverse proxy config that 404s uncredentialed
  requests and allows only the narrowest path that works.
- Grep every repository I deploy for my existing VPN's address range before we migrate.
  Services carry their own allowlists and they fail one at a time, later, in isolation.
- Tell me plainly what this costs. Private routing is an L4 proxy, so every user will
  arrive as one source address — say what of mine breaks because of that.

When you are done, write what you built into a document in my repo: the addresses, the
route id, which credential lives where, the cutover order, and the rollback. Include the
things that surprised you, not just the steps that worked.
```

---

## Using it with an existing VPN

Add this paragraph:

```text
I currently use <Tailscale / WireGuard / OpenVPN> and want to retire it. Follow
docs/cutover.md: move machine clients before people, prove the new path by IP before
touching DNS, and do not turn the old VPN off on cutover day — it is my only fallback
into a machine I cannot physically reach.
```

## If the agent gets stuck

Point it at [`docs/troubleshooting.md`](docs/troubleshooting.md) and ask the one question
that splits the problem in half:

```text
Read the connector's log while I make the request. Did the traffic arrive at all?
Nothing logged means it never left the client or Cloudflare never routed it — look at
the Split Tunnel exclusions and which device profile my device actually matches.
"connection refused" means it arrived and nothing is listening — look at the binds.
```
