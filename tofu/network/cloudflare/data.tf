# The VM addresses DNS points at come from the provider network layers' state (READ-ONLY) — this layer
# never manages IPs. Each exposes `ips` (VM name => address); local.vm_provider (dns.tf) picks per VM.
data "terraform_remote_state" "excloud" {
  backend = "s3"
  config = {
    bucket = "vritti-tfstate"
    key    = "network/excloud/terraform.tfstate"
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
  }
}

data "terraform_remote_state" "aws" {
  backend = "s3"
  config = {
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
  }
}
