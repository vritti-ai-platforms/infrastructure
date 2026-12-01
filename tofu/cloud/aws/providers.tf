# Credentials come from Infisical as TF_VAR_* (mapped to the variables below); no raw env reads.
#   TF_VAR_AWS_EC2_ACCESS_KEY_ID, TF_VAR_AWS_EC2_SECRET_ACCESS_KEY -> aws
# Explicit static keys on purpose — the env's AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY are the R2 keys.
provider "aws" {
  region     = var.aws_region
  access_key = var.AWS_EC2_ACCESS_KEY_ID
  secret_key = var.AWS_EC2_SECRET_ACCESS_KEY

  default_tags {
    tags = {
      Project   = "vritti"
      ManagedBy = "tofu"
      Layer     = "cloud/aws"
    }
  }
}
