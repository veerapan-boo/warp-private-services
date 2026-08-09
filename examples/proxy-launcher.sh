#!/bin/bash
# Launcher for the reverse proxy, run by the system service manager as root.
#
# Root is needed for one reason: the private vhosts listen on :443 and macOS has
# no CAP_NET_BIND_SERVICE. On Linux, grant the capability instead and run this
# unprivileged — the address setup below still needs root, so split it out.
set -eu

TOKEN_FILE=/etc/proxy/dns-api-token      # 0600, root-owned
CADDYFILE=/etc/proxy/Caddyfile
CADDY=/usr/local/bin/caddy
PRIVATE_IP=192.0.2.1

# The DNS-01 token is read from a 0600 file at start time rather than embedded
# in the service definition. Unit files and plists are world-readable; a live
# credential in one is a credential every local process can read.
[ -r "$TOKEN_FILE" ] || { echo "missing $TOKEN_FILE" >&2; exit 78; }
set -a
. "$TOKEN_FILE"
set +a
export CLOUDFLARE_API_TOKEN

# The private address WARP reaches through the tunnel. cloudflared advertises
# 192.0.2.1/32 into the account routing table and forwards to it here, so the
# address has to exist on this host before the proxy tries to bind it.
#
# It lives in this script rather than a separate service unit because this
# script already runs as root and is already the thing that must not start
# before the address is up. A separate unit would add an ordering dependency
# between two services that most init systems cannot express, and the failure
# would surface only after a reboot — the worst possible time on a machine you
# reach remotely. Re-adding an existing alias is a harmless EEXIST.
case "$(uname -s)" in
	Darwin) /sbin/ifconfig lo0 alias "$PRIVATE_IP" netmask 255.255.255.255 2>/dev/null || true ;;
	Linux)  ip addr add "$PRIVATE_IP/32" dev lo 2>/dev/null || true ;;
esac

# Only needed while an old mesh-VPN address is still bound alongside the new
# one. Without it the proxy starts before the interface exists, fails to bind,
# and the service manager throttles the restart loop. Delete this together with
# the old `bind` addresses in the Caddyfile.
for _ in $(seq 1 60); do
	ip_out=$(command -v tailscale >/dev/null 2>&1 && tailscale ip -4 2>/dev/null || echo skip)
	[ "$ip_out" = "skip" ] && break
	printf '%s' "$ip_out" | grep -q '^100\.' && break
	sleep 2
done

exec "$CADDY" run --config "$CADDYFILE" --adapter caddyfile
