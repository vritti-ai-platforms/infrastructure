# Credentials come from Infisical as TF_VAR_* (mapped to the variables below); no raw env reads.
#   TF_VAR_EXCLOUD_API_KEY, TF_VAR_EXCLOUD_ORG_ID   -> excloud
provider "excloud" {
  api_key = var.EXCLOUD_API_KEY
  org_id  = var.EXCLOUD_ORG_ID
}
