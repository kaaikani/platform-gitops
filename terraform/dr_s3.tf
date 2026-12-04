# DR Phase 1, Steps 3 + 4 -- S3 cross-region replication (CRR).
#
# ############################################################################
# ⚠️  CRR ONLY REPLICATES NEW OBJECTS.
#     Objects already in the buckets stay in ap-south-1 -- they are NOT copied
#     automatically. A one-time backfill is required to move them. Until then,
#     assuming "our images are safe in DR" is WRONG.
#     The command is in the comment at the end of this file.
# ############################################################################
#
# Measured size (2026-07-30): ~4.5 GB total, so DR storage is ~11 cents/mo.
# The initial estimate was $5-8 -- off by 50x. Measuring paid off.

locals {
  # source bucket -> DR bucket + storage class. Listed explicitly (not
  # computed) so a rename can never silently point at the wrong destination.
  #
  # 0 GB bucket (wow-vendure, daily-order-sales-reports) and prabhasaaridesigns
  # (0.02 GB) are skipped -- nothing to replicate.
  dr_replicated_buckets = {
    # State bucket. Without replication, losing ap-south-1 blocks the FIRST
    # step of the DR runbook ("terraform apply") -- the state lives only in
    # that region. Circular dependency.
    "kaaikani-tfstate-149536454380" = {
      dr_bucket = "kaaikani-tfstate-dr-149536454380"
      # STANDARD, not IA: the file is small but changes often. STANDARD_IA
      # bills a 30-day minimum per object, so it would cost more.
      storage_class = "STANDARD"
    }

    # 3.56 GB -- customer-facing product images. Failing over without these
    # leaves every image on the storefront broken.
    "cdn.kaaikani.co.in" = {
      dr_bucket     = "cdn-kaaikani-dr-149536454380"
      storage_class = "STANDARD_IA" # DR copy, read only during failover
    }

    "vendure-images-backup" = {
      dr_bucket     = "vendure-images-backup-dr-149536454380"
      storage_class = "STANDARD_IA"
    }

    "avsecomhub-clients-s3-images" = {
      dr_bucket     = "avsecomhub-clients-images-dr-149536454380"
      storage_class = "STANDARD_IA"
    }
  }
}

# --- Source side: versioning. MANDATORY for CRR -- the rule cannot be created
# without it.
# Note: s3.tf manages only the bucket "shells"; versioning is a separate
# resource, so it can be added without importing the bucket. That is why the
# tfstate bucket (not managed by Terraform) can also appear in this list.
resource "aws_s3_bucket_versioning" "source" {
  for_each = local.dr_replicated_buckets

  bucket = each.key
  versioning_configuration {
    status = "Enabled"
  }
}

# --- Destination side: DR region buckets + versioning.
resource "aws_s3_bucket" "dr" {
  provider = aws.dr
  for_each = local.dr_replicated_buckets

  bucket = each.value.dr_bucket

  tags = {
    Project = var.project
    Purpose = "dr-replica-of-${each.key}"
  }
}

resource "aws_s3_bucket_versioning" "dr" {
  provider = aws.dr
  for_each = local.dr_replicated_buckets

  bucket = aws_s3_bucket.dr[each.key].id
  versioning_configuration {
    status = "Enabled"
  }
}

# The DR copy must never be publicly accessible.
resource "aws_s3_bucket_public_access_block" "dr" {
  provider = aws.dr
  for_each = local.dr_replicated_buckets

  bucket                  = aws_s3_bucket.dr[each.key].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# --- Replication IAM role. The S3 service assumes it to copy objects.
resource "aws_iam_role" "s3_replication" {
  name        = "vendure-s3-crr-role"
  description = "Assumed by S3 to replicate prod buckets into ${var.dr_region}"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "s3.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = {
    Project = var.project
    Purpose = "dr"
  }
}

resource "aws_iam_role_policy" "s3_replication" {
  name = "vendure-s3-crr"
  role = aws_iam_role.s3_replication.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:GetReplicationConfiguration", "s3:ListBucket"]
        Resource = [for b in keys(local.dr_replicated_buckets) : "arn:aws:s3:::${b}"]
      },
      {
        Effect = "Allow"
        Action = [
          "s3:GetObjectVersionForReplication",
          "s3:GetObjectVersionAcl",
          "s3:GetObjectVersionTagging",
        ]
        Resource = [for b in keys(local.dr_replicated_buckets) : "arn:aws:s3:::${b}/*"]
      },
      {
        Effect = "Allow"
        Action = [
          "s3:ReplicateObject",
          "s3:ReplicateDelete",
          "s3:ReplicateTags",
        ]
        Resource = [for b in local.dr_replicated_buckets : "arn:aws:s3:::${b.dr_bucket}/*"]
      },
    ]
  })
}

# --- Replication rules.
resource "aws_s3_bucket_replication_configuration" "source" {
  for_each = local.dr_replicated_buckets

  # The rule may only be created after versioning is ON on both sides.
  depends_on = [
    aws_s3_bucket_versioning.source,
    aws_s3_bucket_versioning.dr,
  ]

  role   = aws_iam_role.s3_replication.arn
  bucket = each.key

  rule {
    id     = "dr-${var.dr_region}"
    status = "Enabled"

    filter {} # everything in the bucket

    # Disabled: a delete marker on the source must not delete the DR copy.
    # After an accidental delete or a ransomware attack, the DR copy is what
    # saves us.
    delete_marker_replication {
      status = "Disabled"
    }

    destination {
      bucket        = aws_s3_bucket.dr[each.key].arn
      storage_class = each.value.storage_class
    }
  }
}

# ############################################################################
# AFTER APPLY -- backfill existing objects (one-time).
# Until this is done, the DR buckets contain only new objects.
#
#   aws s3 sync s3://cdn.kaaikani.co.in \
#               s3://cdn-kaaikani-dr-149536454380 \
#               --source-region ap-south-1 --region ap-south-2
#
#   aws s3 sync s3://vendure-images-backup \
#               s3://vendure-images-backup-dr-149536454380 \
#               --source-region ap-south-1 --region ap-south-2
#
#   aws s3 sync s3://avsecomhub-clients-s3-images \
#               s3://avsecomhub-clients-images-dr-149536454380 \
#               --source-region ap-south-1 --region ap-south-2
#
# Only 4.5 GB, so `aws s3 sync` is enough -- no S3 Batch Replication job needed.
# The tfstate bucket needs no sync: the next `terraform apply` writes a new
# version, which replicates automatically.
# ############################################################################
