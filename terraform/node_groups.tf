# --- EKS managed node groups, built from the reusable ./modules/node_group ---
# Only the values that DIFFER per node group are passed here; the shared defaults
# (ami_type, capacity_type, disk_size, kube_version) live in the module.

module "app_ng" {
  source = "./modules/node_group"

  cluster_name    = aws_eks_cluster.prod_eks.name
  node_group_name = "vendure-prod-app-ng-x86"
  node_role_arn   = aws_iam_role.eks_node.arn
  subnet_ids      = [aws_subnet.public_1a.id, aws_subnet.public_2b.id, aws_subnet.public_3c.id]
  instance_types  = ["t3a.medium"]
  min_size        = 0
  max_size        = 2
  desired_size    = 0
  labels          = { environment = "production", node-group = "vendure" }
  tags            = { Project = "vendure", Environment = "production", ManagedBy = "aws-cli" }
}

# (2026-11-28: the interim *-1a t3a node groups were removed after the move
#  to the Graviton *-arm groups below. History: ap-south-1c groups -> *-1a
#  (zone move) -> *-arm (t4g + EC2 Name), each as a blue/green swap.)

# --- 2026-11-28: platform + storefront node groups -> Graviton (t4g) + EC2 Name ---
# All images are multi-arch since 2026-11-27/28 (22 platform images checked,
# all 6 app images built amd64+arm64). Same blue/green as the 1a move:
#   1. create these *-arm groups (apply: 4 add = 2 node groups + 2 launch templates)
#   2. cordon + drain the *-1a nodes -> pods move
#   3. delete module.platform_ng_1a / module.storefront_ng_1a  -> DONE 2026-11-28
# The monitoring PVCs are in ap-south-1a, so they re-attach (no data loss).

module "platform_ng_arm" {
  source = "./modules/node_group"

  cluster_name    = aws_eks_cluster.prod_eks.name
  node_group_name = "vendure-prod-platform-ng-arm"
  node_role_arn   = aws_iam_role.eks_node.arn
  subnet_ids      = [aws_subnet.public_1a.id]
  instance_types  = ["t4g.large"] # 2 vCPU / 8 GiB, same as t3a.large
  ami_type        = "AL2023_ARM_64_STANDARD"
  instance_name   = "eks-tools"
  min_size        = 1
  max_size        = 2
  desired_size    = 1
  labels          = { environment = "production", node-group = "platform" }
  tags            = { Project = "platform", Environment = "production" }
}

module "storefront_ng_arm" {
  source = "./modules/node_group"

  cluster_name    = aws_eks_cluster.prod_eks.name
  node_group_name = "vendure-prod-storefront-ng-arm"
  node_role_arn   = aws_iam_role.eks_node.arn
  subnet_ids      = [aws_subnet.public_1a.id]
  instance_types  = ["t4g.medium"] # 2 vCPU / 4 GiB, same as t3a.medium
  ami_type        = "AL2023_ARM_64_STANDARD"
  instance_name   = "eks-shops"
  min_size        = 1
  max_size        = 2
  desired_size    = 1
  labels          = { environment = "production", node-group = "storefront" }
  tags            = { Project = "shops", Environment = "production" }
}

# --- moved{} blocks: tell Terraform each resource is the SAME one, only re-addressed.
# Without these, the refactor would DESTROY the old addresses and CREATE new node groups.
moved {
  from = aws_eks_node_group.prod_eks_ng
  to   = module.app_ng.aws_eks_node_group.this
}


