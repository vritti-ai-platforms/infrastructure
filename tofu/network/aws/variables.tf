variable "aws_region" {
  description = "AWS region for every Vritti VM (Mumbai — serves India + Gulf, like apw1 today)"
  type        = string
  default     = "ap-south-1"
}

variable "availability_zone" {
  description = "AZ whose default subnet the VMs launch in (both VMs share it)"
  type        = string
  default     = "ap-south-1a"
}

variable "vms" {
  description = "VMs hosted on AWS — each gets an Elastic IP named vritti-<name>. Add dev1 here when it's built; remove one only after its DNS has moved (releases the IP)."
  type        = list(string)
  default     = ["cloud", "apw1"]
}

variable "ssh_allowed_cidr" {
  description = "CIDR allowed to SSH into the VMs (admin public IP) — `just ip-update` writes admin.auto.tfvars"
  type        = string
  default     = "49.238.35.31/32"
}

# Cloudflare edge IPv4 ranges (https://www.cloudflare.com/ips-v4). cloud. / api. are proxied, so all
# legit web traffic to the cloud VM arrives from these. Same list as cloud/excloud/security.tf.
variable "cloudflare_ipv4_cidrs" {
  description = "Cloudflare edge IPv4 CIDRs allowed to reach the cloud VM on 80/443"
  type        = list(string)
  default = [
    "173.245.48.0/20", "103.21.244.0/22", "103.22.200.0/22", "103.31.4.0/22",
    "141.101.64.0/18", "108.162.192.0/18", "190.93.240.0/20", "188.114.96.0/20",
    "197.234.240.0/22", "198.41.128.0/17", "162.158.0.0/15", "104.16.0.0/13",
    "104.24.0.0/14", "172.64.0.0/13", "131.0.72.0/22",
  ]
}

# Provider credentials from Infisical (TF_VAR_*). Wired to the provider in providers.tf.
variable "AWS_EC2_ACCESS_KEY_ID" {
  description = "IAM access key for tofu's AWS calls (Infisical: TF_VAR_AWS_EC2_ACCESS_KEY_ID)"
  type        = string
  sensitive   = true
}
variable "AWS_EC2_SECRET_ACCESS_KEY" {
  description = "IAM secret key for tofu's AWS calls (Infisical: TF_VAR_AWS_EC2_SECRET_ACCESS_KEY)"
  type        = string
  sensitive   = true
}
