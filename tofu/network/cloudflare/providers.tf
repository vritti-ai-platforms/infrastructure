# Credentials come from Infisical as TF_VAR_* (mapped to the variables below); no raw env reads.
#   TF_VAR_ANSI_CLOUDFLARE_API_TOKEN                -> cloudflare (also used by ansible)
provider "cloudflare" {
  api_token = var.ANSI_CLOUDFLARE_API_TOKEN
}
