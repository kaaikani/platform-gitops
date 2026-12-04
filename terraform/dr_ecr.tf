# DR Phase 1, Step 5 -- ECR cross-region replication.
#
# ############################################################################
# ⚠️  Like S3 CRR, THIS ONLY REPLICATES NEW IMAGES.
#     Images already in ECR are NOT copied automatically. An image appears in
#     the DR region only after the next deploy.
#     To backfill: `docker pull` + retag + `docker push`, or `crane copy`.
#     Otherwise, wait for the next deploy.
# ############################################################################
#
# What happens without this? During DR we could rebuild from GitHub and push
# -- GitHub is outside AWS, so it is safe. But that adds +45 minutes to RTO.
# $2.34/mo buys back those 45 minutes.
#
# Measured size (2026-07-30): 31.25 GB total.
#   vendure-prod       14.76 GB
#   vendure-test        7.85 GB  <- test image, no DR value, EXCLUDED
#   vendure-client      3.42 GB
#   kaaikanistore       2.04 GB
#   southmithai         1.12 GB
#   prabasaaridesigns   1.04 GB
#   swadkerala          1.02 GB
#   client_vendure      0.00 GB  <- empty; already marked "deletion candidate" in ecr.tf
#
# Excluding vendure-test: 31.25 -> 23.40 GB, $3.13 -> $2.34/mo.
#
# NOTE: do not use "vendure" as a prefix filter -- it would also match
# vendure-test. One filter per repo is explicit and safe.
resource "aws_ecr_replication_configuration" "dr" {
  replication_configuration {
    rule {
      destination {
        region      = var.dr_region
        registry_id = data.aws_caller_identity.current.account_id
      }

      repository_filter {
        filter      = "vendure-prod"
        filter_type = "PREFIX_MATCH"
      }
      repository_filter {
        filter      = "vendure-client"
        filter_type = "PREFIX_MATCH"
      }
      repository_filter {
        filter      = "kaaikanistore"
        filter_type = "PREFIX_MATCH"
      }
      repository_filter {
        filter      = "southmithai"
        filter_type = "PREFIX_MATCH"
      }
      repository_filter {
        filter      = "swadkerala"
        filter_type = "PREFIX_MATCH"
      }
      repository_filter {
        filter      = "prabasaaridesigns"
        filter_type = "PREFIX_MATCH"
      }
    }
  }
}
