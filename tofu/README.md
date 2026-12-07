# Vritti Infrastructure — OpenTofu

Provisions the VMs (Excloud today, AWS EC2 being added) + Cloudflare (DNS/Zero-Trust) as code. State lives in Cloudflare R2.

## Layout — role folder first, provider inside it (each its own state; key = path)
Multi-provider: Excloud AND AWS are both first-class — any role can run on either, and move between them.
```
infrastructure/tofu/
├── network/
│   ├── excloud/      reserved IPs for var.vms + shared vritti-core SG           Key: network/excloud/terraform.tfstate
│   ├── aws/          Elastic IPs for var.vms + vritti-cloud / vritti-core SGs   Key: network/aws/terraform.tfstate
│   └── cloudflare/   DNS, zone SSL, Zero-Trust tunnels + Access                 Key: network/cloudflare/terraform.tfstate
├── cloud/{excloud,aws}/   cloud control-plane VM (cloud-server, its DB, nginx, tunnel) — control plane ONLY
├── apw1/{excloud,aws}/    prod core VM (agent-managed)
├── dev1/{excloud,aws}/    dev core VM (agent-managed) + DbLab — written, NOT applied yet (planned on AWS)
└── modules/               excloud-core-vm, aws-vm
```
Each `<role>/<provider>` key is `<role>/<provider>/terraform.tfstate`.

**Where a VM runs** is two things:
1. **Its IP** — the VM's name is in that provider's network layer `var.vms` (`network/<provider>/variables.tf`).
   IPs exist only where a VM runs. No `prevent_destroy`: removing a name RELEASES its IP (shows as a destroy).
2. **Its DNS** — `local.vm_provider` in `network/cloudflare/dns.tf` (`cloud = "aws"`, `apw1 = "excloud"`, …).

**The active provider is recorded in tofu state:** `network/cloudflare` outputs `vm_provider` (role → provider)
and `vm_ip` (role → active IP). One provider is active per role at a time. Every Ansible recipe in the
justfile targets the role's ACTIVE VM from those outputs — no provider argument, no IP in Infisical.

**Moving a VM** = `just move <role> <provider>` (e.g. `just move apw1 aws`) — the only command that touches a
non-active VM. Prerequisite: the role exists on the target (`"<role>"` in `network/<provider>` `vms` → apply,
then `<role>/<provider>` applied, `just ssh-key`). It asks before each step: prepare target → stop + copy data
→ start on target → flip `vm_provider` + apply `network/cloudflare` (`-refresh=false`) → tunnel; then prints
verify / rollback / cleanup. Cleanup (after a rollback window): `just tf-destroy <role>/<old>`, then remove the
role from the old provider's `vms` (releases its IP). The code for every provider stays.

**dev surfaces follow dev1:** until `dev1` is in `vm_provider`, `dblab.`/`git.dev` stay on the cloud VM's tunnel
and `*.vrittiai.dev` on the cloud IP; adding dev1 moves them to dev1's own tunnel/IP (plus an unproxied
`ns.vrittiai.dev` for dev1's acme-dns).

**acme-dns records for apw1 are in code:** `ns.apw1` (A → apw1's active IP), `acme.apw1` (NS → `ns.apw1`) and
`_acme-challenge.apw1` (CNAME → `var.acme_challenge_targets["apw1"]`) live in `network/cloudflare/dns.tf`, so
`just move apw1 <provider>` repoints `ns.apw1` along with `*.apw1`. Don't add them by hand in the dashboard.

**AWS notes:** Mumbai (`ap-south-1`), default VPC, one AZ. Instances are `t3a` (AMD x86 — every image
is amd64-only, so no Graviton) with **standard** CPU credits (no burst billing), IMDSv2-only, encrypted
gp3 root, no auto-assigned public IP (the Elastic IP is the only one), no EC2 key pair.

## Prerequisites (one-time, per machine)
```bash
brew install opentofu                                   # `tofu` CLI, >= 1.10
brew install infisical/get-cli/infisical                # secrets injector
infisical login --domain=https://infisical.vrittiai.com/api
```

## Secrets
All credentials live in the Infisical **`infrastructure`** project (`prod` env) and
are injected as env vars at run time — nothing sensitive is stored on disk or in `.tf`:

Naming: `TF_VAR_*` = tofu-only, `ANSI_*` = ansible-only, `TF_VAR_ANSI_*` = both (tofu reads it
natively via the `TF_VAR_` prefix; ansible reads the full name). Providers are wired to these
variables in `providers.tf` — no raw-env auto-detection.

| Env var | Purpose |
|---|---|
| `TF_VAR_EXCLOUD_API_KEY`, `TF_VAR_EXCLOUD_ORG_ID` | Excloud provider (`var.EXCLOUD_*`) |
| `TF_VAR_AWS_EC2_ACCESS_KEY_ID`, `TF_VAR_AWS_EC2_SECRET_ACCESS_KEY` | AWS provider (`var.AWS_EC2_*`) — IAM user with EC2 permissions. **Not** the `AWS_*` names: those are the R2 backend's keys, and the provider is wired explicitly so it never picks them up |
| `TF_VAR_ANSI_CLOUDFLARE_API_TOKEN` | Cloudflare provider (`var.ANSI_CLOUDFLARE_API_TOKEN`) — also used by ansible |
| `TF_VAR_GITHUB_IDP_CLIENT_ID`, `TF_VAR_GITHUB_IDP_CLIENT_SECRET` | GitHub Access IdP |
| `TF_VAR_ADMIN_SSH_KEYS` | Exact list of admin devices allowed to SSH into the AWS VMs — `<device-name> <public-key>` per line, pushed via SSM (see below). Shared, no overrides |
| `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` | R2 state backend — **exact names required** (backends can't read variables), so no prefix |

Each layer has its own `.infisical.json`, so `infisical run` needs no `--projectId`.

## SSH access to the AWS VMs
Excloud lets admins in through its own SSH proxy; AWS has none, so each admin device's key must be on the
VM (Ansible + the cutover rsync log in over SSH as `ubuntu` with `~/.ssh/id_rsa`).

**One shared Infisical secret, `TF_VAR_ADMIN_SSH_KEYS`** (`infrastructure` / `prod`) — the exact set of
devices allowed in, one per line: `<device-name> <public-key>` (lowercase name; `#` lines ignored):
```
shashank-mb-m3-pro ssh-rsa AAAA…
shyam-mb ssh-ed25519 AAAA…
```
`just ssh-key` writes that list as the WHOLE `~ubuntu/.ssh/authorized_keys` on every created AWS VM, through
SSM Run Command (no SSH needed for the push). Add a line = grant that device; delete it = revoke. Each key's
comment becomes its device name, so `ssh-keygen -lf ~/.ssh/authorized_keys` on a VM shows who is who.
No personal overrides.

AWS VMs launch with **no** EC2 key pair — the list above is the only way in, so a fresh VM is reachable once
the SSM push lands (minutes).

Port 22 is open only to `ssh_allowed_cidr` (one IP — the office router's public IP covers every office
laptop). `just ip-update` replaces it with the runner's current IP, so running it from home locks the office
out until it is run again from the office.

**One-time AWS setup:** enable Systems Manager **Default Host Management Configuration** in `ap-south-1`
(Systems Manager → Fleet Manager → Account management → Default Host Management Configuration) — every
instance's SSM agent then registers over IMDSv2 with no IAM role on the VM. `infrastructure-user` needs only
`AmazonEC2FullAccess` + `AmazonSSMFullAccess`. A VM not registered yet (e.g. right after enabling DHMC) can
take up to ~30 min; the push is queued and lands automatically.

## Usage — always wrap `tofu` with `infisical run` (or use the justfile: `just tf-plan network/aws`)
First-time / after a full teardown, apply in dependency order — the provider **network** layer first
(cloudflare and the compute roots read its state):

```bash
# 1) Provider network: IPs + SGs (rarely changes)
cd infrastructure/tofu/network/excloud     # or network/aws
infisical run -- tofu init && infisical run -- tofu apply

# 2) DNS + Zero-Trust
cd ../cloudflare
infisical run -- tofu init && infisical run -- tofu apply

# 3) VMs
cd ../../cloud/excloud                      # or cloud/aws, apw1/excloud, apw1/aws
infisical run -- tofu init && infisical run -- tofu apply
```

Day-to-day VM rebuild (IP stays put):
```bash
cd infrastructure/tofu/apw1/excloud
infisical run -- tofu destroy      # VM gone, IP untouched
infisical run -- tofu apply        # VM back on the same IP
```
(`apw1/aws` has EC2 termination protection — it blocks console/API terminate clicks, **not** tofu: the provider switches it off before a destroy/replace.)
