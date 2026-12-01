variable "zone_id" {
  description = "Excloud zone for the reserved IPs"
  type        = number
  default     = 1
}

variable "vms" {
  description = "VMs hosted on Excloud — each gets a reserved IP named vritti-<name>. Remove one only after its DNS has moved (releases the IP)."
  type        = list(string)
  default     = ["cloud", "apw1"]
}

variable "ssh_allowed_cidr" {
  description = "CIDR allowed to SSH into the core VMs (admin public IP) — used by the shared vritti-core SG"
  type        = string
  default     = "49.238.35.31/32"
}

# Provider credentials from Infisical (TF_VAR_*). Wired to the provider in providers.tf.
variable "EXCLOUD_API_KEY" {
  type      = string
  sensitive = true
}
variable "EXCLOUD_ORG_ID" {
  type      = string
  sensitive = true
}
