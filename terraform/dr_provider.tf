### DR Phase 1 -- get data OUT of ap-south-1.
#
# For now, all DR resources live in this same root module and state, using a
# provider alias. Phase 2 will split them into terraform/live/aws-prod and
# terraform/live/aws-dr (the DR state must then live in GCS or a separate
# bucket, so losing ap-south-1 does not also take the DR state with it).
#
# IMPORTANT: Phase 1 runs NOTHING. Only backups, images, secrets and state are
# replicated. The EKS cluster and RDS instance come in Phase 2, and even then
# as code only (not applied), so the standing cost is only ~$4/mo.

provider "aws" {
  alias  = "dr"
  region = var.dr_region
}

data "aws_caller_identity" "current" {}

# Replicating encrypted RDS backups to another region requires a KMS key in
# THAT region. KMS keys are region-scoped: an ap-south-1 key cannot be used
# in ap-south-2.
resource "aws_kms_key" "dr_rds" {
  provider = aws.dr

  description             = "Encrypts replicated vendure-prod-db automated backups in ${var.dr_region}"
  deletion_window_in_days = 30
  enable_key_rotation     = true

  tags = {
    Project = var.project
    Purpose = "dr-rds-backup"
  }
}

resource "aws_kms_alias" "dr_rds" {
  provider = aws.dr

  name          = "alias/vendure-dr-rds"
  target_key_id = aws_kms_key.dr_rds.key_id
}
