# cloud VM on AWS — its OWN state, separate from network/aws (the Elastic IP + SG it attaches) and from
# cloud/excloud (the live Excloud VM, kept until cutover). Same R2 bucket, distinct key.
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # State in Cloudflare R2. This backend reads AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY from the env —
  # those are the R2 keys; the aws provider uses its own TF_VAR_AWS_EC2_* variables (providers.tf).
  backend "s3" {
    bucket = "vritti-tfstate"
    key    = "cloud/aws/terraform.tfstate"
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
