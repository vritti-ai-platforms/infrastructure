variable "aws_region" {
  description = "AWS region (must match network/aws)"
  type        = string
  default     = "ap-south-1"
}

# Admin SSH keys pushed onto the VM via SSM (Infisical: TF_VAR_ADMIN_SSH_KEYS) — one `<device-name> <public-key>`
# per line, the exact set allowed in. Shared value: no personal overrides.
variable "ADMIN_SSH_KEYS" {
  type    = string
  default = ""
}

# Provider credentials from Infisical (TF_VAR_*). Wired to the provider in providers.tf.
variable "AWS_EC2_ACCESS_KEY_ID" {
  type      = string
  sensitive = true
}
variable "AWS_EC2_SECRET_ACCESS_KEY" {
  type      = string
  sensitive = true
}
