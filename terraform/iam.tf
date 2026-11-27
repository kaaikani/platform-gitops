# --- EKS cluster IAM role (assumed by the EKS control plane) ---
resource "aws_iam_role" "eks_cluster" {
  name                 = "vendure-production-eks-cluster-role"
  path                 = "/"
  max_session_duration = 3600
  description          = "Allows the cluster Kubernetes control plane to manage AWS resources on your behalf."

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "eks.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = {
    Project     = "vendure-production"
    Environment = "production"
    ManagedBy   = "manual"
  }
}

resource "aws_iam_role_policy_attachment" "eks_cluster_policy" {
  role       = aws_iam_role.eks_cluster.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

resource "aws_iam_role_policy_attachment" "eks_cluster_vpc_resource_controller" {
  role       = aws_iam_role.eks_cluster.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSVPCResourceController"
}

# --- EKS worker node IAM role (assumed by the EC2 nodes) ---
resource "aws_iam_role" "eks_node" {
  name                 = "vendure-prod-eks-node-role"
  path                 = "/"
  max_session_duration = 3600
  description          = "Allows EC2 instances to call AWS services on your behalf."

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = {
    Project     = "vendure-production"
    Environment = "production"
    ManagedBy   = "manual"
  }
}

resource "aws_iam_role_policy_attachment" "node_ssm" {
  role       = aws_iam_role.eks_node.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "node_cni" {
  role       = aws_iam_role.eks_node.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy"
}

resource "aws_iam_role_policy_attachment" "node_ecr" {
  role       = aws_iam_role.eks_node.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}

resource "aws_iam_role_policy_attachment" "node_worker" {
  role       = aws_iam_role.eks_node.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy"
}

# 2026-11-28: the GCP escape-hatch user is no longer managed here. `removed`
# drops it from state WITHOUT deleting it (AWS DeleteUser fails while it still
# has access keys). Delete it by hand once the keys are gone.
removed {
  from = aws_iam_user.gcp_transfer
  lifecycle {
    destroy = false
  }
}
