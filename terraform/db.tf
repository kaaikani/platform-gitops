resource "aws_db_instance" "prod_db" {
  lifecycle {
    prevent_destroy = true # guard: Terraform refuses to destroy/replace prod DB
  }

  # engine_version: upgraded 8.0.45 -> 8.4.11 in the console, outside Terraform
  # (Nov 2026). Exact version on purpose -- "8.4" plans as a real change that
  # could start an upgrade. After any auto minor upgrade, bump this to match.
  identifier        = "vendure-prod-db"
  engine            = "mysql"
  engine_version    = "8.4.11"
  instance_class    = "db.t4g.medium" # 2026-11-27: Graviton (console change, mirrored here)
  allocated_storage = 20
  # ~10 GB of 20 GB is already used (50%). If storage fills up, RDS goes
  # read-only and production goes down. This prevents that -- AWS grows the
  # volume automatically up to 30 GB. If it never grows, the cost is ZERO.
  # Caution: RDS storage can only be increased, never reduced (dump/restore is
  # the only way back).
  max_allocated_storage = 30
  storage_type          = "gp3"
  storage_encrypted     = true
  username              = "admin"
  port                  = 3306
  multi_az              = false
  publicly_accessible   = false
  # Resource references, not name strings -- Terraform now knows the dependency
  # graph, and the same code can build these in an empty region (DR).
  db_subnet_group_name = aws_db_subnet_group.prod.name
  parameter_group_name = aws_db_parameter_group.prod_84.name
  # Proposed 1 -> 3. We deploy 1+ times a day, 42% of them on Fri/Sat/Sun. With
  # 1 day, corruption from a Friday deploy found on Monday morning has no
  # restore point left. 3 days covers that weekend gap -- that is the minimum.
  # Multi-AZ was ruled out, so backups are our only recovery path.
  # Changing one non-zero value to another causes no outage (only 0 <-> non-zero
  # reboots). Data is 10 GB, free backup allowance is 20 GB -> cost $0.
  # Live value is 1 (set in the console, Nov 2026, accepted as fine); matched
  # here so Terraform does not change it. DR replication keeps its own 3 days
  # (dr_rds.tf).
  backup_retention_period = 1

  # Windows are in UTC. The old maintenance window "wed:02:36-wed:03:06" UTC was
  # Wednesday 08:06 IST -- business hours for ecommerce. AWS uses the maintenance
  # window for OS patching and minor engine auto-upgrades, which on single-AZ
  # means a REBOOT = downtime. Both windows were therefore moved to India's
  # low-traffic hours (1-4 AM IST).
  #   backup      20:00-20:30 UTC       = daily 01:30-02:00 AM IST
  #   maintenance tue:21:30-22:30 UTC   = Wednesday 03:00-04:00 AM IST
  # The two must not overlap -- AWS rejects it. Changing a window causes zero
  # downtime.
  backup_window      = "20:00-20:30"
  maintenance_window = "tue:21:30-tue:22:30"

  deletion_protection             = true
  vpc_security_group_ids          = [aws_security_group.rds.id]
  copy_tags_to_snapshot           = true
  enabled_cloudwatch_logs_exports = ["audit", "error", "slowquery"]
  performance_insights_enabled    = true
  skip_final_snapshot             = false
  apply_immediately               = false
  tags = {
    vendure = "RDS"
  }
}

# As of 2026-07-30, `test-db-1` no longer exists in AWS (DBInstanceNotFound) --
# it was deleted from the console. Its entry was still in state, so Terraform
# saw it as "missing" and planned to RE-CREATE it ($15/mo,
# publicly_accessible=true, port 3306 open to 0.0.0.0/0 via test_sg).
#
# That is why this resource block was removed. No object in AWS + no block in
# config = Terraform does nothing, no destroy either. No `state rm` needed.
#
# LESSON: without drift detection, a console-side delete is silently reversed
# by the NEXT `terraform apply` -- and since CI auto-applies, merging even an
# unrelated PR will trigger it.
#
# resource "aws_db_instance" "test_db" {
#   publicly_accessible          = true
#   identifier                   = "test-db-1"
#   engine                       = "mysql"
#   engine_version               = "8.0.44"
#   instance_class               = "db.t3.micro"
#   allocated_storage            = 20
#   storage_type                 = "gp3"
#   storage_encrypted            = true
#   username                     = "admin"
#   port                         = 3306
#   multi_az                     = false
#   db_subnet_group_name         = "test_db_sn"
#   parameter_group_name         = "test"
#   backup_retention_period      = 0
#   vpc_security_group_ids       = [aws_security_group.test_sg.id, "sg-0389219fe7a2bddbb"]
#   copy_tags_to_snapshot        = true
#   performance_insights_enabled = false
#   skip_final_snapshot          = true
#   apply_immediately            = false
#   tags = {
#     vendure = "RDS"
#   }
# }