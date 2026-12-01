# AWS network layer — Elastic IPs, security groups and the SSH key pair for the AWS VMs. Its OWN
# state, so a `tofu destroy` in cloud/aws or apw1/aws can never release an IP. Same R2 bucket,
# different key. network/cloudflare points DNS at these IPs once a VM is cut over (local.vm_ip).
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # State stays in Cloudflare R2 like every other layer. NOTE: this backend reads AWS_ACCESS_KEY_ID /
  # AWS_SECRET_ACCESS_KEY from the env — those are the R2 keys, NOT AWS keys. The aws provider is wired
  # to its own TF_VAR_AWS_EC2_* variables in providers.tf so the two never collide.
  backend "s3" {
    bucket = "vritti-tfstate"
    key    = "network/aws/terraform.tfstate"
    region = "auto"

    endpoints = {
      s3 = "https://45131bc1e1eb60fabc1b7991b762489f.r2.cloudflarestorage.com"
    }

    skip_credentials_validation = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_s3_checksum            = true
    use_path_style              = true

    use_lockfile = true
  }
}
