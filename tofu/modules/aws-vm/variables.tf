# Reusable AWS VM (cloud, apw1, apw2, …): one Ubuntu 24.04 amd64 EC2 instance on a pre-allocated
# Elastic IP + security group from network/aws. Parameterized so each VM root is a ~10-line thin root.
# No backend/provider here — those live in the calling root.

variable "name" {
  description = "Short VM name, e.g. cloud / apw1. Drives the instance + volume names (vritti-<name>)."
  type        = string
}

variable "instance_type" {
  description = "EC2 instance type. x86_64 only — every Vritti image is built amd64-only (no Graviton)."
  type        = string
}

variable "root_gib" {
  description = "Root gp3 volume size (GiB). Docker, the stack and its Postgres all live on root."
  type        = number
}

variable "subnet_id" {
  description = "Subnet to launch in (network/aws output subnet_id)."
  type        = string
}

variable "sg_ids" {
  description = "Security group ids to attach (network/aws outputs)."
  type        = list(string)
}

variable "key_name" {
  description = "Optional EC2 key pair (launch-time key only). Default null: no key pair — admin keys come from admin_ssh_keys via SSM."
  type        = string
  default     = null
}

variable "eip_allocation_id" {
  description = "Elastic IP allocation id (network/aws) to associate — the VM's permanent public IP."
  type        = string
}

variable "admin_ssh_keys" {
  description = <<-EOT
    The EXACT set of SSH keys allowed to log in as `ubuntu`, one device per line: `<device-name> <public-key>`
    e.g.  shashank-mb-m3-pro ssh-rsa AAAA…
          shyam-mb ssh-ed25519 AAAA…
    From Infisical TF_VAR_ADMIN_SSH_KEYS (shared — no personal overrides). Pushed through SSM Run Command and
    written as the WHOLE authorized_keys file, so deleting a line revokes that device. Blank lines and lines
    starting with # are ignored. Empty = no push (the VM keeps its launch key pair key).
  EOT
  type        = string
  default     = ""

  validation {
    condition = alltrue([
      for l in split("\n", var.admin_ssh_keys) : can(regex(
        "^[a-z0-9][a-z0-9-]{1,40}\\s+(ssh-(ed25519|rsa)|ecdsa-sha2-nistp(256|384|521)|sk-(ssh-ed25519|ecdsa-sha2-nistp256)@openssh\\.com)\\s+[A-Za-z0-9+/=]+(\\s.*)?$",
        trimspace(l)
      )) if trimspace(l) != "" && !startswith(trimspace(l), "#")
    ])
    error_message = "Each admin_ssh_keys line must be `<device-name> <public-key>` — lowercase name (a-z, 0-9, -) then ONE OpenSSH public key (the .pub line, never a private key)."
  }
}

variable "termination_protection" {
  description = "Block console/API termination (prod VMs). Does NOT block tofu: the AWS provider disables it before a destroy/replace."
  type        = bool
  default     = false
}

variable "cpu_credits" {
  description = "Burstable CPU credit mode: standard (bill can't grow; throttles under sustained load) or unlimited."
  type        = string
  default     = "standard"
}
