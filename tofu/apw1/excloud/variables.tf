# Provider credentials + SSH key from Infisical (TF_VAR_*). Sizing/SG defaults live in the module.
variable "EXCLOUD_API_KEY" {
  type      = string
  sensitive = true
}
variable "EXCLOUD_ORG_ID" {
  type      = string
  sensitive = true
}
variable "SSH_PUBLIC_KEY" {
  description = "SSH public key used only if this Excloud VM is ever CREATED again. Ignored on the live VM (ignore_changes) — Excloud's SSH proxy handles logins. Optional: TF_VAR_SSH_PUBLIC_KEY is no longer required."
  type        = string
  default     = ""
}
