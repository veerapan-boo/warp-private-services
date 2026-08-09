# Security model

What this architecture protects, what it does not, and the mistakes that are easy to make
because nothing complains when you make them.

---

## What actually keeps a service private

**Routing, and only routing.** The service is private because the reverse proxy answers on
an address that is reachable only from inside your tunnel. There is no firewall rule and
no authentication layer in front of it.

Two consequences worth internalising:

1. **A stray `bind` undoes everything.** Adding a listener on a routable interface, or a
   catch-all vhost, exposes the service with nothing in the configuration objecting.
2. **The hostnames are public.** Issuing a certificate publishes the name to Certificate
   Transparency logs, so every private hostname you have is discoverable. Scanners will
   try them. The names are not the secret — the routing is.

Anything genuinely sensitive should have its own authentication too. Treat the private
address as the outer wall, not the only one.

---

## Credentials, and where they must not be

### `cert.pem` — account-wide, do not leave it on a server

`cloudflared tunnel login` produces an origin certificate that authorises **every zone and
tunnel on the account**. It is convenient — it makes `cloudflared tunnel route ip add`
work — and it is far more authority than a connector host needs.

Keep it off the machine. Use a scoped API token for route management, or run the login on
a workstation and delete the file afterwards. A compromised connector should not be a
compromised account.

### Tunnel tokens must not go in service definitions

`systemd` units in `/etc/systemd/system` and macOS plists in `/Library/LaunchDaemons` are
world-readable. A tunnel token in an `ExecStart` line is readable by every local process
and is included in any configuration backup, screenshot, or paste of that file.

Read credentials from a `0600` file at start time instead — see
[`examples/proxy-launcher.sh`](examples/proxy-launcher.sh).

> This is not hypothetical. A live tunnel token was pasted into a chat transcript because
> it was on a `--token` line in a unit file that was displayed while debugging something
> else. **Deleting the file is not a remedy — rotate.** Delete the tunnel and create a new
> one; there is no other way to invalidate a run token.

### API tokens: scope them, and keep one per job

- DNS-01 certificates: **Zone · DNS · Edit**, that zone only.
- Route management: **Account · Cloudflare Tunnel · Edit**.
- Reading device profiles: **Account · Zero Trust · Read** (Edit only if you must change
  them).

Separate files, `0600`, never in the repository, never in a commit message, never pasted
into a chat. Verify a token's reach before trusting it — the DNS token in this example
sees zero accounts, which is exactly right.

### Access service tokens

The secret is shown **once**. Write it directly where it is going. `chmod 600` the config
file afterwards — application configs usually land `0644` and now hold a credential.

Rotate by creating a new token, deploying it, then deleting the old one. Never the reverse.

---

## Redacting before you display

When showing a config file that may contain a credential, **check the actual on-disk
format first**. A redaction regex written for `--token=VALUE` does not match
`--token VALUE`, and the file prints in full.

Prefer allow-listing what to show over blocking what to hide:

```bash
# fragile: assumes a format
sed -E 's/(--token|TOKEN=)[A-Za-z0-9._-]+/\1<redacted>/' config

# safer: prove presence without revealing anything
grep -c 'token' config
sed -E 's/(token|secret|password)[[:space:]:=]+.*/\1: <redacted, present>/I' config
```

---

## Defence in depth on anything public

Every hostname exposed through the tunnel gets two independent checks:

1. **Cloudflare Access** at the edge — rejects before the request reaches your machine.
2. **A gate in the reverse proxy** — in version control, reviewed like code.

The second exists because the first is edited in a console: a policy deleted, a wizard's
default `Allow` left in place, an application scoped to the wrong hostname. Each silently
removes the only lock.

Constrain the proxy gate to the narrowest thing that works. An ingest endpoint should
expose the write path and nothing else, so a bypassed Access policy still does not reach
the admin API.

---

## What an attacker gets from each compromise

| Compromised | Reach |
|---|---|
| A WARP-enrolled laptop | Everything on the private network, as that user. Revoke the device in Zero Trust. |
| An Access service token | The one application its policy names, nothing else. Delete the token. |
| The connector host | Local services and the tunnel's own credentials — **not** the account, provided `cert.pem` is absent. |
| A DNS API token | DNS for that zone. Enough to redirect traffic; not enough to read it, since TLS still terminates on your host. |
| The Cloudflare account | Everything. Use a hardware key for MFA. |

---

## Operational notes

- **Turning off your other VPN removes your fallback.** On a machine behind NAT with no
  inbound port, the tunnel becomes the only way in. Keep a second path until the new one
  has held for weeks.
- **Rate limiting degrades after the switch.** Everyone arrives as one source address, so
  per-IP throttles put all users in one bucket. Move those controls to Access identity.
- **Audit what an application logs.** Client-IP fields become meaningless; the useful
  identity is in `Cf-Access-Jwt-Assertion`.
- **Rotate on decommission.** Deleting files from a disk you do not own is not deletion.
  When a host is retired, rotate every credential that ever touched it.

---

## Reporting

This repository is example configuration, not a running service. If you find an error that
would lead someone into an insecure setup, open an issue.
