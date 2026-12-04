# DR Phase 1, Step 2 -- RDS cross-region automated backup replication.
#
# The MOST IMPORTANT item on this list. Orders, customers and Razorpay payment
# records have no other copy. Lost S3 images can be re-uploaded and lost ECR
# images can be rebuilt from GitHub, but a lost orders table means a lost
# business.
#
# Backup replication ($1-2/mo), not a read replica ($55/mo). The trade-off:
#   read replica       -> RPO a few seconds, ~5 min to promote
#   backup replication -> RPO 15-30 min,     ~30-45 min to restore
# Same reasoning as the decision to skip Multi-AZ -- no paying for an idle
# standby.
#
# Backups must be enabled on the source DB (retention > 0), otherwise this
# resource cannot be created.
resource "aws_db_instance_automated_backups_replication" "prod_db" {
  provider = aws.dr # This resource must live in the DESTINATION region

  source_db_instance_arn = aws_db_instance.prod_db.arn
  # Own value, not prod's backup_retention_period: prod runs at 1 day, and a
  # change here forces REPLACEMENT, which drops the replicated backups.
  retention_period = 1
  kms_key_id       = aws_kms_key.dr_rds.arn
}
