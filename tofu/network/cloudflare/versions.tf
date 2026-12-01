# Cloudflare network layer — DNS, zone settings, Zero-Trust tunnels + Access. Its OWN state, separate
# from the provider network layers (network/excloud, …) whose IPs it points DNS at. Same R2 bucket,
# different key.
#
# This state used to live at key network/terraform.tfstate (when tofu/network held Excloud + Cloudflare
# together); it was moved here with `tofu init -migrate-state`, and the Excloud resources were moved out
# to network/excloud with `tofu state mv`.
terraform {
  required_version = ">= 1.10"

  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 4"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3"
    }
  }

  backend "s3" {
    bucket = "vritti-tfstate"
    key    = "network/cloudflare/terraform.tfstate"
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
