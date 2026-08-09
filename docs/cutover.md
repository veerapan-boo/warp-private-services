# Cutover

Migrating from an existing VPN with no downtime, and no step you cannot undo.

The ordering rule that matters: **move the things that cannot re-route themselves first.**
A browser can be told to try a different address. A server pushing data on a five-second
loop cannot, and it will not tell you it stopped.

---

## The sequence

```mermaid
flowchart TD
    A["1 · Build the new path alongside the old<br/>bind both addresses, add the route"] --> B
    B["2 · Move machine clients<br/>add a second destination, keep the first"] --> C
    C["3 · Confirm data arrives by the new path"] --> D
    D["4 · Remove the old destination from machine clients"] --> E
    E["5 · Prove the new path from a real device<br/>by IP, before DNS moves"] --> F
    F["6 · Flip DNS ── the cutover"] --> G
    G["7 · Drop the old bind, the old wait loop, the old vhost"] --> H
    H["8 · Turn off the old VPN"]

    F -.->|"rollback: edit the record back"| E
    style F fill:#fff4e5,stroke:#f38020,stroke-width:2px
```

Everything up to step 6 is additive. Step 6 is the only switch, and it is a DNS record.

---

## 1 · Build alongside

- Create the private address and bind it **in addition to** the existing VPN address.
- Add the route to the account routing table.
- Add any new public hostnames, with their gates, and validate the tunnel config.

Nothing changes for existing users. Verify from the server that both addresses answer:

```bash
for a in <MESH_VPN_IP> 192.0.2.1; do
  curl -so /dev/null -w "$a -> %{http_code}\n" \
    --resolve app.example.com:443:$a https://app.example.com/healthz
done
```

Both should be identical. **If one differs, stop and find out why** — that difference is a
service making its own decision about the source address, and it will not fix itself later.

## 2 · Move machine clients, keeping the old destination

Most shippers accept several destinations and send to each independently, so one being
unreachable does not block the other. Add the new one; leave the old one in place.

If both destinations reach the same receiver, check it de-duplicates identical entries
before running them in parallel. Most do.

## 3 · Confirm the new path is actually carrying data

Not "the config looks right" — look at the receiving end, or at the proxy's access log for
that hostname. A client that silently fails over to its working destination looks exactly
like one that is fine.

## 4 · Remove the old destination

Now the machine client is off the old VPN entirely. Nothing else is.

## 5 · Prove the new path from a real device

Before touching DNS, from a device with the new client installed:

```bash
# pure routing: no DNS, no TLS, no SNI
curl -sI http://192.0.2.1:9000/

# TLS and vhost matching, bypassing the still-unchanged DNS record
curl -sI --resolve app.example.com:443:192.0.2.1 https://app.example.com/
```

Only when both answer does the DNS flip make sense. Skipping this means a failure after
the flip has two possible causes instead of one.

## 6 · Flip DNS — the cutover

Change each private `A` record from the VPN address to `192.0.2.1`. Keep them **DNS only**
(grey cloud); proxying them would publish them.

Both addresses are still bound, so this changes which path clients take and nothing else.

**Rollback:** set the records back. That is the entire procedure.

## 7 · Remove the old path

Once you are confident — days, not minutes:

- drop the old address from every `bind`
- delete any "wait for the old VPN interface" loop in the launcher
- remove vhosts that existed only to serve the old transport
- grep the repository for the old address range and clean up what turns up

## 8 · Turn off the old VPN

Last. Not on cutover day.

If it is the only other way into the machine, keep it installed but stopped for a while
longer. A remote machine behind NAT with exactly one way in is one bad config reload away
from needing someone physically present.

---

## What to check before you start

- [ ] Grep every deployed repository for the old VPN address range. Services carry their
      own allowlists, and they fail one at a time, later, in isolation.
- [ ] List everything that is *not* a browser: log shippers, metrics agents, backup jobs,
      webhooks, health checks. Each needs a decision in step 2.
- [ ] Confirm which device profile your test device actually uses, if the Zero Trust
      account has more than one.
- [ ] Make sure you have a second way into the machine that does not depend on either VPN.
