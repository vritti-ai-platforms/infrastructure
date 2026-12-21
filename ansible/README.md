# Vritti Ansible

Two independent sub-projects, each self-contained (own `ansible.cfg`, `.infisical.json`, static
inventory) and pinned to its own Infisical project. Shared `roles/` at the top.

| Sub-project | Dir | Infisical project | Target | Does |
|---|---|---|---|---|
| **cloud** | `cloud/` | **infrastructure** / `prod` | the ONE cloud control-plane VM | host + cloud compose stack (nginx, cloud-web SPA, cloud-server, pg/redis/nats, TLS, cloudflared) — control plane only |
| **core** | `core/` | **vritti-core** / `<env>` (`/agent`) | ANY agent-hosted core VM (apw1, dev1, apw2…) | bootstrap (base + docker + GHCR login) **and** deploy/enroll the `vritti-application-agent`, in one pass; on dev VMs (`ENABLE_DBLAB=true`) also ZFS + DbLab |

The **core stack itself** (pg, redis, nats, core-server, commerce, nginx) is materialized by the
**agent** from cloud's signed desired-state — not by Ansible. `core/site.yml` only preps the host and
starts the agent.

## Layout

```
roles/   base docker zfs tls geoip cloud_stack cloudflared agent dblab ws-agent   # shared by the sub-projects
requirements.yml

cloud/                       # FIXED cloud VM · infrastructure/prod
  .infisical.json  ansible.cfg
  inventory.yml              # one host; IP from tofu via `just ansi-cloud <provider> <action>` (no hardcode)
  group_vars/cloud.yml
  site.yml                   # base+docker+zfs+tls+geoip+cloud_stack+cloudflared
  nginx.yml                  # re-render cloud nginx + hot reload (no full redeploy)
  update-cloud-images.yml    # refresh cloud-server image + cloud-web bundle in place

core/                        # REUSABLE core VM · vritti-core/<env> (/agent)
  .infisical.json  ansible.cfg
  inventory.yml              # ONE placeholder host; all per-VM data comes from --env's /agent secrets
  group_vars/core.yml
  site.yml                   # base+docker(GHCR login)+agent
```

There is **no tofu dynamic inventory** and no `group_vars/all.yml` — both sides are static, and every
per-host value comes from Infisical, so Ansible needs no tofu/R2 creds.

## cloud — the fixed control-plane VM

`cloud/.infisical.json` pins **infrastructure / prod**. Run it through the justfile — it targets the cloud VM's
**active** provider, read from tofu state (`tofu/network/cloudflare` output `vm_ip`), never typed or kept in
Infisical:

```bash
ansible-galaxy collection install -r requirements.yml       # once (from ansible/)
just ansi-cloud images    # refresh cloud-server image + cloud-web bundle in place
just ansi-cloud nginx     # re-render + hot-reload nginx
just ansi-cloud all       # full converge: host + Postgres, migrations, cloud-server, nginx, backups, tunnel
just move cloud excloud   # move the cloud VM to another provider (prepare, copy DB, start, flip DNS)
```

`all` takes a full backup **only where needed** — per repo (1 = local, 2 = R2), when its newest full is missing or
older than `cloud_backup_full_max_age_days` (8; the Sunday cron keeps a healthy repo under 7). A routine `all` takes
no backup; it warns when a full is over 8 days old (weekly cron failing) or any backup is over 2 days old (nightly
incrementals failing).

`all` **refuses to start on an empty `/opt/vritti/pgdata`** (that would create a new, empty cloud DB). `just move` copies
the data before starting; for a truly brand-new environment run `just ansi-cloud all fresh`.

`cloud_stack` does **not** read cloud-server's app secrets from `infrastructure` — it exports them from
the **vritti-cloud** project's `production` env (via a machine identity) at deploy time. This project is
deploy machinery only.

## core — any agent-hosted VM, selected by `--env`

`core/.infisical.json` pins **vritti-core**. **Everything per-VM lives in that env's `/agent` folder**
(so pass `--path=/agent`), which means the inventory and files never change per VM — you select the VM
purely by `--env`:

```bash
cd core
just ansi-core apw1      # prod core — targets apw1's ACTIVE VM (IP from tofu state)
just ansi-core dev1      # dev core (+ DbLab) — once dev1 is built
```

**Per-env `/agent` secrets:**

| Secret | Purpose |
|---|---|
| `GHCR_USERNAME`, `GHCR_TOKEN` | GHCR login (docker role) so the agent image can be pulled |
| `DEPLOYMENT_ID`, `ENROLL_TOKEN` | agent enrollment (enroll token is single-use) |
| `ALLOW_ACME_DNS` | `true` only where the deployment manages its own edge (opens `:53` for acme-dns); omit for `edge:external` VMs like the cloud dev core |

**Adding a new core VM (e.g. apw2):** create its Infisical env with the six secrets above and run
`infisical run --env=apw2 --path=/agent -- ansible-playbook site.yml`. No file edits — that's the whole
point of the shared play + placeholder inventory.

### DbLab + the dev core live on dev1 (not the cloud VM)

The cloud VM is control plane only. The dev core is its own agent-hosted VM (**dev1**, `tofu/dev1/`), run by
the same `core/` play. Its env sets `ENABLE_DBLAB=true`, which adds the `zfs` role (sparse file-vdev pool) and
the `dblab` role (DbLab container on the agent's network, restoring from apw1's pgBackRest repo in R2 — set
`CORE_BACKREST_R2_ENDPOINT/_BUCKET/_ACCESS_KEY/_SECRET_KEY` + `CORE_BACKREST_REPO2_CIPHER_PASS` in that env, equal
to apw1's). Its Zero-Trust tunnel (dblab., git.dev) connects with `just ansi-core-apw1-tunnel start dev1` and
`TUNNEL_ORIGIN_SERVICES=dblab-ui,gitea` in the env.

### Historical: the cloud VM used to run a core agent too (the dev core)

The cloud VM is provisioned by `cloud/` **and** hosts one `core` deployment — the dev core on
`*.vrittiai.dev`. That deployment is **`edge: external`**: the agent runs only `core-server:3002` on the
shared `vritti-core-net`, and the cloud stack's nginx is its edge (serves `*.vrittiai.dev` with the
`*.vrittiai.dev` LE cert). So `env=dev` has **no `ALLOW_ACME_DNS`** — the cloud VM opens no `:53`.

## Secrets — Infisical only (no ansible-vault)

Every secret comes from Infisical, injected as env vars by `infisical run`; plays read them with
`lookup('env', 'NAME')`. `cloud/` reads `ANSI_*` / `TF_VAR_ANSI_*` from **infrastructure/prod**; `core/`
reads the unprefixed `/agent` secrets above from **vritti-core**.

## Notes

- **DbLab** (cloud VM) restores the prod core DB from the R2 pgBackRest repo and serves thin clones;
  inert until backups exist. Keep `dblab.` behind Zero-Trust.
- **Cloud DB backups** — postgres archives WAL + runs pgBackRest → R2 once `ANSI_CLOUD_BACKREST_R2_BUCKET`
  is set.
- **Customer/core deployments never route secrets through Ansible** — the agent generates machine secrets
  on the VM and decrypts sealed human secrets locally. `core/` provides only the host + the agent's
  `deployment_id`/`enroll_token`; the secret-store connection arrives in the signed desired-state.
- **IPs from tofu state only** — every recipe targets a role's ACTIVE VM (`tofu/network/cloudflare` output
  `vm_ip`); `just move` is the only thing that touches a non-active VM. No IP lives in Infisical.
```
