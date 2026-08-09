# warp-private-services

Reach your self-hosted services from anywhere, with real TLS and no VPN mesh — using
Cloudflare Tunnel and the WARP client as the only thing your devices install.

This is a **worked example**, not a framework. Every file here ran in production. The
placeholders are the only thing that changed.

---

## What problem this solves

You run services on a machine at home or in an office. You want them:

- reachable from your laptop and phone, wherever they are
- **not** reachable from the internet
- served over `https://` with a real certificate, not a warning page
- working on a connection with **no inbound ports** — behind NAT, CGNAT, a landlord's
  router, a mobile hotspot

The usual answer is a mesh VPN on every device. This is the other answer: your machine
dials **out** to Cloudflare and stays there, and your devices get in by being logged into
your Zero Trust team.

## What it is not

- Not a way to expose services publicly. That is one flag away and deliberately not here.
- Not a Cloudflare tutorial. It assumes you can find the dashboard and read an error.
- Not free of trade-offs. [`docs/decisions.md`](docs/decisions.md) lists what you lose.

---

## The shape

```mermaid
flowchart TB
    subgraph devices["Your devices"]
        L["laptop · phone<br/>WARP client<br/>logged into your team"]
    end

    subgraph cf["Cloudflare"]
        E["Edge"]
        A["Access<br/>(identity / service tokens)"]
        R["Private routing table<br/>192.0.2.1/32 → your tunnel"]
    end

    subgraph host["Your machine — no inbound ports"]
        C["cloudflared<br/>(dials out)"]
        P["Reverse proxy<br/>binds 192.0.2.1:443"]
        S1["app :4000"]
        S2["metrics :3000"]
        S3["internal API :8080"]
    end

    M["log shipper<br/>(a server, not a person)"]

    L -->|"private IP traffic"| E
    E --> R --> C
    M -->|"https + service token"| E
    E --> A -->|"public hostname, gated"| C
    C --> P
    P --> S1 & S2 & S3

    style devices fill:#e8f0fe,stroke:#4285f4
    style cf fill:#fff4e5,stroke:#f38020
    style host fill:#e6f4ea,stroke:#34a853
```

Two paths arrive at the same reverse proxy:

| Path | For | Auth | DNS |
|---|---|---|---|
| **Private network** | people, in a browser | WARP enrolment in your team | `A` record → `192.0.2.1`, DNS-only |
| **Public hostname + Access** | machines with no VPN client | Access service token | `CNAME` → tunnel, proxied |

---

## How a request actually flows

**A person opening `https://app.example.com`:**

1. Their device is running WARP, logged into your Zero Trust team.
2. DNS returns `192.0.2.1` — a public record, pointing at an address that is useless to
   anyone not in your tunnel.
3. WARP's Split Tunnel does not exclude that address, so the packet enters the tunnel.
4. Cloudflare looks up `192.0.2.1/32` in your private routing table, finds your connector,
   and forwards the IP traffic to it.
5. `cloudflared` opens a connection to `192.0.2.1:443` on its own host.
6. The reverse proxy, bound to that address, matches on `Host` and proxies to the service.
7. TLS is a real publicly-trusted certificate, obtained over DNS-01 — which needs no
   inbound port and does not care that the address is private.

**A server pushing data to `https://logs.example.com`:**

1. Its request hits the Cloudflare edge over a normal public hostname.
2. Access checks the service-token headers and drops anything that fails, at the edge.
3. Survivors go down the tunnel to the reverse proxy, which **checks again** and only
   allows the one path that accepts writes.

---

## Files

| | |
|---|---|
| [`examples/Caddyfile`](examples/Caddyfile) | the whole access model — private binds, public gate |
| [`examples/cloudflared-config.yml`](examples/cloudflared-config.yml) | tunnel ingress, and what is *not* in it |
| [`examples/proxy-launcher.sh`](examples/proxy-launcher.sh) | creates the private address, then starts the proxy |
| [`examples/log-shipper-client.yml`](examples/log-shipper-client.yml) | service-token auth from a machine |
| [`docs/setup.md`](docs/setup.md) | build it from nothing, in order |
| [`docs/cutover.md`](docs/cutover.md) | migrating off an existing VPN with no downtime |
| [`docs/troubleshooting.md`](docs/troubleshooting.md) | the traps, and how to tell them apart |
| [`docs/decisions.md`](docs/decisions.md) | why each choice, and what it costs |
| [`SECURITY.md`](SECURITY.md) | the threat model and the mistakes worth not making |
| [`PROMPT.md`](PROMPT.md) | hand this to an AI agent to build it for you |

---

## The five things worth knowing before you start

**1. `192.0.2.1` is not arbitrary.** WARP's Split Tunnel ships in *Exclude* mode, and the
default exclusion list contains every RFC1918 range **and** the CGNAT range. Pick any
normal private address and your traffic silently never enters the tunnel. `192.0.2.0/24`
is TEST-NET-1 (RFC 5737) — reserved for documentation, excluded by nothing, and can never
be a real destination. See [`docs/decisions.md`](docs/decisions.md#why-a-documentation-range).

**2. Bind two addresses during a migration.** If you are coming from an existing VPN, bind
the old address and the new one at the same time. The DNS record becomes the only switch,
and the rollback is the same edit backwards.

**3. A locally-managed tunnel cannot get routes from the dashboard or the CLI.** The
dashboard says routes live in your config file. They do not, and cannot. The CLI wants an
account-wide credential you should not put on a connector host. Use a scoped API token.
See [`docs/troubleshooting.md`](docs/troubleshooting.md#adding-a-private-route).

**4. Every user arrives as one source address.** Private routing is an L4 proxy: the
connector terminates the client's connection and opens its own. Anything you have that is
keyed on client IP — rate limits, allowlists, audit logs — stops distinguishing users.
Access identity replaces it; an address never did that job well anyway.

**5. Your apps may hold their own copy of the access model.** Before you assume a service
is address-agnostic, grep every deployed repo for your old VPN range. One of ours had its
own allowlist and refused the new path while everything else worked.

---

## Cost

Cloudflare Zero Trust's free tier covers this for a small team: WARP, Access
applications, service tokens, and private network routing. Tunnel bandwidth is not metered.
You need a domain on Cloudflare for DNS-01 certificates.

---

## License

MIT. The configuration is example material — read it, do not paste it.
