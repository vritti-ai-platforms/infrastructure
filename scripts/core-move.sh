#!/usr/bin/env bash
# Helpers for moving an agent-hosted CORE VM (apw1, dev1, …) between providers. Called by `just move <role>
# <provider>` — run directly only to resume a move by hand. Everything is relayed through THIS laptop: both
# VMs trust its SSH key, so they never need to trust each other.
#
#   scripts/core-move.sh prepull <old-ip> <new-ip>   pull the exact image digests the old VM runs onto the new one
#                                                    (no downtime — makes the agent's first reconcile fast)
#   scripts/core-move.sh copy    <old-ip> <new-ip>   STOP the old agent + whole stack (downtime starts), copy the stack
#                                                    data + the agent's identity to the new VM, verify
#   scripts/core-move.sh wait    <new-ip>            wait until the agent has the stack up + healthy on the new VM
#
# What `copy` moves:
#   /opt/vritti-core   the stack root — pgdata (Postgres), gitea (repos + SSH host keys), nats (JetStream
#                      streams + consumer positions), acme-dns (its registrations back the _acme-challenge
#                      CNAMEs), letsencrypt (current certs), nginx, pgbackrest conf, www (web bundles)
#                      — EXCEPT logs/ (stays behind) and backup/ (the LOCAL pgBackRest repo: the agent
#                      re-creates its stanza + takes a fresh full; the history lives on in the R2 repo)
#   /var/lib/vritti-agent  the agent's identity: keys, enrollment.json, machine-generated secrets (the DB role
#                      passwords). NEVER re-enroll after a move — a fresh identity mints secrets that don't
#                      match the copied pgdata.
#   /etc/vritti-agent  its env file (Ansible re-renders it anyway)
#
# Rules: never two agents / two Postgres at once (they share one R2 backup stanza). The old agent is DISABLED
# as well as stopped, so a reboot can't bring it back. Rollback (before the new VM takes real writes):
#   new: sudo systemctl disable --now vritti-agent; docker stop $(docker ps -q)
#   old: sudo systemctl enable --now vritti-agent            (the agent brings its stack back)
set -euo pipefail

ssh_() { ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=30 -o ServerAliveCountMax=10 "ubuntu@$1" "$2"; }
PATHS="opt/vritti-core var/lib/vritti-agent etc/vritti-agent"
# Byte + file totals of what `copy` moves (logs/ and backup/ excluded) — identical on both sides after a copy.
SUM='sudo sh -c "cd / && find opt/vritti-core var/lib/vritti-agent etc/vritti-agent \( -path opt/vritti-core/logs -o -path opt/vritti-core/backup \) -prune -o -type f -printf \"%s\n\" 2>/dev/null | awk \"{b+=\\\$1; n++} END {print b, n}\""'

cmd="${1:-}"; shift || true
case "$cmd" in

prepull)
  old="${1:?usage: $0 prepull <old-ip> <new-ip>}"; new="${2:?usage: $0 prepull <old-ip> <new-ip>}"
  # RepoDigests is an IMAGE field: resolve each running container to its image id first, then its pullable digest.
  imgs=$(ssh_ "$old" 'docker image inspect --format "{{index .RepoDigests 0}}" $(docker inspect --format "{{.Image}}" $(docker ps -q)) 2>/dev/null | grep "@sha256:" | sort -u' || true)
  [ -n "$imgs" ] || { echo "prepull: no running image digests found on $old" >&2; exit 1; }
  echo "── pre-pulling $(echo "$imgs" | wc -l | tr -d ' ') images from $old's running stack onto $new ──"
  for i in $imgs; do echo "  $i"; ssh_ "$new" "sudo docker pull -q '$i' >/dev/null"; done
  echo "✓ images present on $new"
  ;;

copy)
  old="${1:?usage: $0 copy <old-ip> <new-ip>}"; new="${2:?usage: $0 copy <old-ip> <new-ip>}"
  [ "$old" != "$new" ] || { echo "old and new are the same host" >&2; exit 1; }
  echo "── checks ──"
  ssh_ "$old" 'sudo test -f /var/lib/vritti-agent/enrollment.json && sudo test -f /opt/vritti-core/pgdata/pgdata/PG_VERSION' \
    || { echo "old ($old): no enrolled agent / no core Postgres data here" >&2; exit 1; }
  ssh_ "$new" 'command -v docker >/dev/null' \
    || { echo "new ($new): docker missing — the move's prepare step hasn't run" >&2; exit 1; }
  if ssh_ "$new" 'systemctl is-active --quiet vritti-agent || docker ps --format "{{.Names}}" | grep -qxE "vritti-agent|postgres"'; then
    echo "new ($new): an agent or postgres is RUNNING — refusing (two agents must never run at once)" >&2; exit 1
  fi
  if ssh_ "$new" 'sudo test -n "$(sudo ls -A /opt/vritti-core 2>/dev/null)"' && [ "${FORCE:-0}" != 1 ]; then
    echo "new ($new): /opt/vritti-core is not empty — re-run with FORCE=1 to replace it (e.g. a previous attempt)" >&2; exit 1
  fi
  echo "old $old: $(ssh_ "$old" 'sudo du -sh --exclude=logs --exclude=backup /opt/vritti-core | cut -f1') to copy (logs/, backup/ excluded) + agent identity"
  echo "new $new: ready"

  read -r -p "STOP the agent + whole stack on $old (DOWNTIME starts) and copy to $new? [y/N] " ok
  [ "$ok" = y ] || [ "$ok" = Y ] || { echo "aborted — nothing changed"; exit 0; }

  echo "── stopping $old: agent (disabled too), then the stack — Postgres last ──"
  ssh_ "$old" 'sudo systemctl disable --now vritti-agent'
  ssh_ "$old" 'docker ps --format "{{.Names}}" | grep -vx postgres | xargs -r docker stop -t 30 >/dev/null; docker stop -t 120 postgres >/dev/null 2>&1 || true'
  [ "$(ssh_ "$old" 'docker inspect -f "{{.State.Running}}" postgres')" = false ] \
    || { echo "old ($old): postgres still running — not copying a live data dir" >&2; exit 1; }
  ssh_ "$old" 'docker logs --tail 30 postgres 2>&1 | grep -q "database system is shut down"' \
    && echo "postgres shut down cleanly" \
    || echo "WARN: no clean-shutdown line in the postgres log — Postgres will run crash recovery on start (safe, slower)"

  echo "── copying $old → laptop → $new ──"
  ssh_ "$old" "sudo tar -C / --numeric-owner --exclude=opt/vritti-core/logs --exclude=opt/vritti-core/backup -cf - $PATHS | gzip -1" \
    | ssh_ "$new" "sudo rm -rf /opt/vritti-core /var/lib/vritti-agent /etc/vritti-agent && gzip -dc | sudo tar -C / --numeric-owner -xf -"

  echo "── verifying ──"
  a="$(ssh_ "$old" "$SUM")"; b="$(ssh_ "$new" "$SUM")"
  echo "old: bytes files = $a"; echo "new: bytes files = $b"
  [ "$a" = "$b" ] || { echo "MISMATCH — do not start the agent; re-run with FORCE=1" >&2; exit 1; }
  echo "✓ copied + verified. The old agent on $old is stopped AND disabled (rollback: sudo systemctl enable --now vritti-agent)."
  ;;

wait)
  new="${1:?usage: $0 wait <new-ip>}"
  echo "── waiting for the agent to bring the stack up on $new (up to 15 min) ──"
  for i in $(seq 1 90); do
    st=$(ssh_ "$new" 'for c in postgres core-server nginx; do printf "%s=%s " $c "$(docker inspect -f "{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}" $c 2>/dev/null || echo absent)"; done')
    echo "  [$((i*10))s] $st"
    case "$st" in *postgres=healthy*core-server=healthy*nginx=healthy*) echo "✓ stack healthy on $new"; exit 0;; esac
    sleep 10
  done
  echo "stack not healthy after 15 min — check: ssh ubuntu@$new 'docker ps; docker logs --tail 50 vritti-agent'" >&2; exit 1
  ;;

*) sed -n '2,13p' "$0"; exit 1 ;;
esac
