variable "dns_zone_name" {
  description = "Cloudflare zone (domain) that DNS records live under"
  type        = string
  default     = "vrittiai.com"
}

variable "dns_dev_zone_name" {
  description = "Cloudflare zone for the dev namespace (first-level wildcard, proxiable on Free)"
  type        = string
  default     = "vrittiai.dev"
}

# Provider credentials from Infisical (TF_VAR_*). Wired to the provider in providers.tf.
variable "ANSI_CLOUDFLARE_API_TOKEN" {
  description = "Cloudflare API token — also consumed by ansible (TF_VAR_ANSI_CLOUDFLARE_API_TOKEN)"
  type        = string
  sensitive   = true
}

# role => the _acme-challenge CNAME target for that role's acme-dns account (<uuid>.acme.<role>.vrittiai.com).
# The UUID is created by acme-dns the FIRST time the agent registers, so it can't be known before the VM is up:
# on a brand-new role leave it out, apply, let the agent register (it reports the target in the setup wizard /
# logs), then add it here and apply again. It is stable across `just move` as long as the stack data (which
# holds acmedns.json) is copied with the VM. Public DNS data, not a secret.
variable "acme_challenge_targets" {
  description = "role => _acme-challenge CNAME target for that role's acme-dns account"
  type        = map(string)
  default = {
    apw1 = "3bedad01-7ce8-4384-98b4-9067dbce29d9.acme.apw1.vrittiai.com"
    dev1 = "3a82a1e3-7f2f-4f38-a0c1-cee62e7fc052.acme.dev1.vrittiai.com"
  }
}
