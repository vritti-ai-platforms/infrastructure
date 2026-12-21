# Cloudflare DNS — permanent. The records point at VM addresses owned by the provider network layers
# (network/excloud, network/aws), read through remote state in data.tf. local.vm_provider says which
# provider each VM runs on; moving a VM = change its entry there (after its VM is up on the new provider).

data "cloudflare_zones" "main" {
  filter {
    name = var.dns_zone_name
  }
}

# Separate zone for the dev namespace. vrittiai.dev is its OWN registrable domain, so *.vrittiai.dev
# is a FIRST-level wildcard — free Universal SSL covers it AND it can be proxied on the Free plan
# (unlike *.dev.vrittiai.com, a second-level wildcard that would need Advanced Certificate Manager).
data "cloudflare_zones" "dev" {
  filter {
    name = var.dns_dev_zone_name
  }
}

locals {
  cf_zone_id     = data.cloudflare_zones.main.zones[0].id
  cf_dev_zone_id = data.cloudflare_zones.dev.zones[0].id

  # Which provider each VM's DNS points at. The VM must exist there — i.e. be listed in that provider's
  # network layer (var.vms → an IP) and have its <vm>/<provider> root applied. Cutover / move back = flip
  # one word here and apply. dev1 is the dev deployment: *.vrittiai.dev, dblab. and git.dev follow it.
  vm_provider = {
    cloud = "aws"
    apw1  = "aws"
    dev1  = "aws"
  }

  # try(): a provider layer that hosts nothing (or was fully destroyed) has no `ips` output — treat it as empty
  # instead of failing every plan. vm_ip below still errors if vm_provider names a provider without that role.
  provider_ips = {
    excloud = try(data.terraform_remote_state.excloud.outputs.ips, {})
    aws     = try(data.terraform_remote_state.aws.outputs.ips, {})
  }

  vm_ip = { for vm, provider in local.vm_provider : vm => local.provider_ips[provider][vm] }

  # Wildcards — one A record per VM; nginx on each VM does host-based routing (api., dblab.,
  # cloud., admin., per-tenant, ...) and terminates TLS via Let's Encrypt.
  #   vm      = "cloud" | "apw1"  (which VM's reserved IP to point at)
  #   proxied = false for wildcards — proxied WILDCARDS need a Cloudflare Business plan, and
  #             nginx handles TLS anyway. (A specific record could be proxied.)
  #
  # NO apex "*" catch-all — the cloud VM serves only explicit hostnames (cloud./api. here +
  # admin./dblab. via zero-trust tunnel CNAMEs); undefined subdomains must NOT land on it.
  # The dev core lives on its own zone now (*.vrittiai.dev, below) — the old *.dev.vrittiai.com
  # wildcard was retired with that migration (cert + nginx moved to *.vrittiai.dev).
  dns_records = {
    "*.apw1" = { vm = "apw1", proxied = false } # *.apw1.vrittiai.com → apw1 VM (AP-West-1: India + Gulf)
    "*.dev1" = { vm = "dev1", proxied = false } # *.dev1.vrittiai.com → dev1 VM (the dev deployment's own edge)

    # cloud. is PROXIED (orange cloud): DNS returns Cloudflare IPs (origin hidden), CF terminates
    # TLS + runs DDoS/WAF, then reaches nginx over the internet (Full-Strict, validated against the
    # Let's Encrypt cert). The security group then locks :80/:443 to Cloudflare ranges so the origin
    # can't be hit directly. A SPECIFIC record beats the "*" wildcard, so this wins for cloud.
    cloud = { vm = "cloud", proxied = true }

    # api. is the PUBLIC machine API (agent enroll/desired-state/status). Proxied like cloud. — CF
    # WAF/DDoS/rate-limiting at the edge, firewall stays CF-locked — but NOT Access-gated: the agent
    # authenticates with its own Ed25519 + enroll token, so no service token lives on any VM.
    api = { vm = "cloud", proxied = true }
  }
}

# Zone SSL mode — managed in code so it can't drift. Full (Strict) is REQUIRED for the proxied
# cloud./api. records: Cloudflare reaches nginx over HTTPS and validates its Let's Encrypt cert (with
# Flexible the origin's http->https redirect would loop). Only `ssl` is managed here — every other
# zone setting (always_use_https, min_tls_version, etc.) stays at its current live value (computed,
# not touched), so re-adding this resource preserves the zone exactly instead of resetting it.
resource "cloudflare_zone_settings_override" "main" {
  zone_id = local.cf_zone_id

  settings {
    ssl = "strict"
  }

  # `initial_settings` is a computed "before" snapshot the provider re-derives every plan, causing a
  # perpetual phantom in-place diff even though no live setting changes. Ignore it so plans stay clean
  # and real drift stands out.
  lifecycle {
    ignore_changes = [initial_settings]
  }
}

resource "cloudflare_record" "app" {
  for_each = local.dns_records

  zone_id = local.cf_zone_id
  name    = each.key
  type    = "A"
  content = local.vm_ip[each.value.vm]
  proxied = each.value.proxied
  ttl     = each.value.proxied ? 1 : 300 # TTL must be 1 (auto) when proxied

  # Take over an existing record of the same name instead of erroring (clean cutover).
  allow_overwrite = true
  comment         = "managed by tofu (network layer)"
}

# --- vrittiai.dev zone -----------------------------------------------------------------------
# *.vrittiai.dev → cloud VM, PROXIED (orange). First-level wildcard, so free Universal SSL issues
# the edge cert and the Free plan permits proxying it. CF terminates TLS at the edge; nginx on the
# cloud VM is the origin (must carry a *.vrittiai.dev LE cert once SSL mode is flipped to Strict).
resource "cloudflare_record" "dev_wildcard" {
  zone_id         = local.cf_dev_zone_id
  name            = "*"
  type            = "A"
  content         = local.vm_ip[local.dev_host] # follows the dev deployment (zerotrust.tf: local.dev_host)
  proxied         = true
  ttl             = 1 # must be auto when proxied
  allow_overwrite = true
  comment         = "managed by tofu (network layer)"
}

# Dev zone SSL mode — Full (Strict), same posture as the main zone. Safe to enforce now because
# nothing serves *.vrittiai.dev yet; when the cloud VM's nginx comes up it MUST present a valid
# *.vrittiai.dev Let's Encrypt cert (DNS-01) or CF returns 526. No later flip needed.
resource "cloudflare_zone_settings_override" "dev" {
  zone_id = local.cf_dev_zone_id

  settings {
    ssl = "strict"
  }

  lifecycle {
    ignore_changes = [initial_settings]
  }
}

# dev1 runs its OWN edge (agent nginx + a *.vrittiai.dev Let's Encrypt wildcard via the bundled acme-dns, like
# apw1). acme-dns' nameserver ns.vrittiai.dev must resolve to the VM itself — but the proxied wildcard above
# would answer with Cloudflare IPs — so it gets an explicit UNPROXIED record (a specific name beats the
# wildcard). The _acme-challenge CNAME + acme NS delegation the agent reports are still added as for apw1.
resource "cloudflare_record" "dev_acme_ns" {
  count = local.dev_host == "dev1" ? 1 : 0

  zone_id         = local.cf_dev_zone_id
  name            = "ns"
  type            = "A"
  content         = local.vm_ip[local.dev_host] # == dev1 whenever this record exists
  proxied         = false
  ttl             = 300
  allow_overwrite = true
  comment         = "managed by tofu (dev1 acme-dns nameserver)"
}

# --- acme-dns delegation for VMs that run their OWN edge (agent nginx + bundled acme-dns) --------------------
# The agent issues the *.<role>.vrittiai.com wildcard over DNS-01 through acme-dns on the VM, and before every
# Let's Encrypt call it checks three records on the public resolvers (vritti-agents deploy/acme.go,
# dnsDelegationReady):
#   1. ns.<role>              A      -> the VM's public IP
#   2. acme.<role>            NS     -> ns.<role>.vrittiai.com
#   3. _acme-challenge.<role> CNAME  -> <uuid>.acme.<role>.vrittiai.com
#
# These used to be added by hand in the dashboard. That broke `just move apw1 aws`: the move repointed the
# *.apw1 wildcard, but the hand-made ns.apw1 record stayed on the old Excloud IP — and a specific record
# always beats the wildcard, so the agent sat on "awaiting dns delegation" forever. Managing them here
# means ns.<role> follows local.vm_ip like every other record, so a move repoints it too.
#
# Only roles that are also in local.vm_provider get records (a role must have an IP to point at).
locals {
  acme_edge_roles = toset([for role in ["apw1", "dev1"] : role if contains(keys(local.vm_provider), role)])

  # Challenge CNAMEs only once their target is known (see var.acme_challenge_targets).
  acme_challenge_roles = {
    for role in local.acme_edge_roles : role => var.acme_challenge_targets[role]
    if try(var.acme_challenge_targets[role], "") != ""
  }
}

# 1. Nameserver host for the role's acme-dns. UNPROXIED — it must answer with the VM's own IP.
resource "cloudflare_record" "acme_ns_host" {
  for_each = local.acme_edge_roles

  zone_id         = local.cf_zone_id
  name            = "ns.${each.key}"
  type            = "A"
  content         = local.vm_ip[each.key]
  proxied         = false
  ttl             = 300
  allow_overwrite = true # take over the old hand-made record
  comment         = "managed by tofu (${each.key} acme-dns nameserver)"
}

# 2. Delegate the challenge zone acme.<role> to that nameserver. Never changes on a move.
resource "cloudflare_record" "acme_zone_ns" {
  for_each = local.acme_edge_roles

  zone_id         = local.cf_zone_id
  name            = "acme.${each.key}"
  type            = "NS"
  content         = "ns.${each.key}.${var.dns_zone_name}"
  ttl             = 300
  allow_overwrite = true
  comment         = "managed by tofu (${each.key} acme-dns zone delegation)"
}

# 3. Point the wildcard's DNS-01 challenge name at the acme-dns account's subdomain.
resource "cloudflare_record" "acme_challenge" {
  for_each = local.acme_challenge_roles

  zone_id         = local.cf_zone_id
  name            = "_acme-challenge.${each.key}"
  type            = "CNAME"
  content         = each.value
  proxied         = false
  ttl             = 300
  allow_overwrite = true
  comment         = "managed by tofu (${each.key} acme-dns challenge)"
}
