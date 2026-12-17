module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 20.31"

  cluster_name                             = "${var.prefix}-eks"
  cluster_version                          = "1.35"
  cluster_endpoint_public_access           = true
  enable_cluster_creator_admin_permissions = true

  vpc_id     = aws_vpc.main.id
  subnet_ids = aws_subnet.app[*].id

  cluster_addons = {
    coredns    = {}
    kube-proxy = {}
    vpc-cni    = {}
  }

  eks_managed_node_groups = {
    app = {
      name           = "${var.prefix}-ng"
      iam_role_name            = "${var.prefix}-ng-role"
      iam_role_use_name_prefix = false
      instance_types = ["c7i-flex.large"]
      min_size       = 2
      max_size       = 4
      desired_size   = 2
      subnet_ids     = aws_subnet.app[*].id
    }
  }
}

output "eks_cluster_name" { value = module.eks.cluster_name }
