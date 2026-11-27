# TEMPORARY - DO NOT COMMIT. Local-only workaround so `terraform plan -target`
# works while the 5 orphan aws_sesv2_email_identity.dr[...] objects (from
# PR #6, never merged) sit in state. Delete this file after the 1a move.
provider "aws" {
  alias  = "ses_dr"
  region = "ap-southeast-1"
}
