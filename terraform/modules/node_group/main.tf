# Generic EKS managed node group. Every value comes from a variable, so the
# same block can produce app-ng, platform-ng, storefront-ng, etc.
resource "aws_eks_node_group" "this" {
  cluster_name    = var.cluster_name
  node_group_name = var.node_group_name
  node_role_arn   = var.node_role_arn
  subnet_ids      = var.subnet_ids
  instance_types  = var.instance_types
  capacity_type   = var.capacity_type
  ami_type        = var.ami_type
  # With a launch template the disk is set there; EKS rejects disk_size + LT.
  disk_size = var.instance_name == null ? var.disk_size : null
  version   = var.kube_version

  # Only when instance_name is set: a launch template that gives the EC2
  # instances (and their root disks) a Name tag, which EKS node groups cannot
  # do on their own. No image_id / user_data / SGs here, so EKS still picks the
  # AMI from ami_type and attaches the cluster security group as before.
  dynamic "launch_template" {
    for_each = var.instance_name == null ? [] : [1]
    content {
      id      = aws_launch_template.this[0].id
      version = aws_launch_template.this[0].latest_version
    }
  }

  scaling_config {
    min_size     = var.min_size
    max_size     = var.max_size
    desired_size = var.desired_size
  }

  labels = var.labels
  tags   = var.tags

  # desired_size is owned at RUNTIME by the cluster-autoscaler / Karpenter / HPA,
  # not by Terraform. Without this, every apply resets the count back to the value
  # in node_groups.tf and terminates any node the autoscaler had added.
  # min_size / max_size stay managed here on purpose — those are the guardrails.
  lifecycle {
    ignore_changes = [scaling_config[0].desired_size]
  }
}

resource "aws_launch_template" "this" {
  count       = var.instance_name == null ? 0 : 1
  name_prefix = "${var.node_group_name}-"
  description = "Name tag + root disk for EKS node group ${var.node_group_name}"

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = var.disk_size
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  tag_specifications {
    resource_type = "instance"
    tags          = merge(var.tags, { Name = var.instance_name })
  }

  tag_specifications {
    resource_type = "volume"
    tags          = merge(var.tags, { Name = var.instance_name })
  }

  lifecycle {
    create_before_destroy = true
  }
}
