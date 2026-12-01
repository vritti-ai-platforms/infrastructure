#!/usr/bin/env bash
# Copy the cloud control-plane Postgres data dir (/opt/vritti/pgdata) from the OLD cloud VM to the NEW one —
# the data step of moving the cloud VM between providers (e.g. Excloud → AWS). Relayed through THIS laptop:
# both VMs already trust its SSH key, so they never need to trust each other.
#
#   scripts/cloud-db-copy.sh <old-ip> <new-ip>
#
# What it does (it asks before touching anything):
#   1. checks both VMs: old has pgdata; new is prepared (`just ansi-cloud <new-provider> prep`), runs NO postgres,
#      and has no pgdata yet (FORCE=1 to overwrite a previous attempt's copy)
#   2. STOPS the whole cloud stack + cloudflared on the old VM — downtime starts (cloud-server/admin down; the
#      core agents keep running prod on their last desired-state)
#   3. confirms Postgres shut down cleanly, then streams pgdata (tar | gzip, numeric owners) old → laptop → new
#   4. verifies byte + file counts match
# Then: `just ansi-cloud <new-provider> all` (brings the stack up on the copied data), then flip DNS.
#
# Rollback before DNS moves: on the old VM `cd /opt/vritti && docker compose start && docker start cloudflared`.
set -euo pipefail

old="${1:?usage: $0 <old-ip> <new-ip>}"
new="${2:?usage: $0 <old-ip> <new-ip>}"
[ "$old" != "$new" ] || { echo "old and new are the same host" >&2; exit 1; }
ssh_() { ssh -o BatchMode=yes -o ConnectTimeout=10 "ubuntu@$1" "$2"; }

echo "── checks ──"
ssh_ "$old" 'sudo test -f /opt/vritti/pgdata/pgdata/PG_VERSION' \
  || { echo "old ($old): no Postgres data dir at /opt/vritti/pgdata/pgdata" >&2; exit 1; }
echo "old $old: pgdata $(ssh_ "$old" 'sudo du -sh /opt/vritti/pgdata | cut -f1'), PG $(ssh_ "$old" 'sudo cat /opt/vritti/pgdata/pgdata/PG_VERSION')"
ssh_ "$new" 'command -v docker >/dev/null' \
  || { echo "new ($new): docker missing — run: just ansi-cloud <new-provider> prep" >&2; exit 1; }
if ssh_ "$new" 'docker ps --format "{{.Names}}" | grep -qx postgres'; then
  echo "new ($new): a postgres container is RUNNING — refusing to overwrite a live database" >&2; exit 1
fi
if ssh_ "$new" 'sudo test -n "$(sudo ls -A /opt/vritti/pgdata 2>/dev/null)"' && [ "${FORCE:-0}" != 1 ]; then
  echo "new ($new): /opt/vritti/pgdata is not empty — re-run with FORCE=1 to replace it" >&2; exit 1
fi
echo "new $new: ready (docker present, no postgres running, pgdata empty or FORCE=1)"

read -r -p "STOP the cloud stack + cloudflared on $old (downtime starts) and copy pgdata to $new? [y/N] " ok
[ "$ok" = y ] || [ "$ok" = Y ] || { echo "aborted — nothing changed"; exit 0; }

echo "── stopping the stack on $old ──"
ssh_ "$old" 'cd /opt/vritti && docker compose stop && (docker stop cloudflared >/dev/null 2>&1 || true)'
[ "$(ssh_ "$old" 'docker inspect -f "{{.State.Running}}" postgres')" = false ] \
  || { echo "old ($old): postgres is still running — not copying a live data dir" >&2; exit 1; }
ssh_ "$old" 'docker logs --tail 20 postgres 2>&1 | grep -q "database system is shut down"' \
  && echo "postgres shut down cleanly" \
  || echo "WARN: no clean-shutdown line in the postgres log — the copy will still need crash recovery on start (safe, just slower)"

echo "── copying pgdata $old → laptop → $new ──"
ssh_ "$old" 'sudo tar -C /opt/vritti --numeric-owner -cf - pgdata | gzip -1' \
  | ssh_ "$new" 'sudo mkdir -p /opt/vritti && sudo rm -rf /opt/vritti/pgdata && gzip -dc | sudo tar -C /opt/vritti --numeric-owner -xf -'

echo "── verifying ──"
sum='sudo sh -c "du -sb /opt/vritti/pgdata | cut -f1; find /opt/vritti/pgdata -type f | wc -l" | tr "\n" " "'
a="$(ssh_ "$old" "$sum")"; b="$(ssh_ "$new" "$sum")"
echo "old: bytes files = $a"; echo "new: bytes files = $b"
[ "$a" = "$b" ] || { echo "MISMATCH — do not continue; re-run with FORCE=1" >&2; exit 1; }

cat <<NEXT
✓ pgdata copied and verified. The old stack on $old stays STOPPED (rollback: docker compose start + docker start cloudflared).
Next:
  1. just ansi-cloud <new-provider> all     # stack up on the copied DB (migrations no-op), cloudflared reconnects
  2. set vm_provider.cloud = "<new-provider>" in tofu/network/cloudflare/dns.tf → just tf-apply network/cloudflare
NEXT
