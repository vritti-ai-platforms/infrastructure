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
