# A real Kubernetes cluster on AWS (EKS), for short demos. It is billed for every
# hour it exists, so create and remove it with scripts/aws-environment.ps1.
terraform {
  required_version = ">= 1.5"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }
}

provider "aws" {
  region  = var.region
  profile = var.profile

  default_tags {
    tags = { project = "taskflow" }
  }
}

# --- Network: two public subnets, so there is no NAT gateway to pay for

resource "aws_vpc" "main" {
  # checkov:skip=CKV2_AWS_11:Flow logs cost money and this network lives for a few hours
  cidr_block           = "10.20.0.0/16"
  enable_dns_hostnames = true
  tags                 = { Name = var.name }
}

resource "aws_default_security_group" "closed" {
  vpc_id = aws_vpc.main.id # no rules: nothing may use the default group
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
}

resource "aws_subnet" "public" {
  # checkov:skip=CKV_AWS_130:Nodes need a public address because there is no NAT gateway. Their security group lets nobody in
  count                   = 2
  vpc_id                  = aws_vpc.main.id
  cidr_block              = cidrsubnet(aws_vpc.main.cidr_block, 4, count.index)
  availability_zone       = "${var.region}${["a", "b"][count.index]}"
  map_public_ip_on_launch = true
  tags = {
    Name                     = "${var.name}-${count.index}"
    "kubernetes.io/role/elb" = "1" # load balancers may be placed here
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }
}

resource "aws_route_table_association" "public" {
  count          = 2
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# TaskFlow has no login, so only this computer may open it
resource "aws_network_acl" "public" {
  # checkov:skip=CKV_AWS_231:Replies to outgoing connections arrive on high ports, and the node security group blocks everything else
  vpc_id     = aws_vpc.main.id
  subnet_ids = aws_subnet.public[*].id

  ingress {
    rule_no    = 100
    action     = "allow"
    protocol   = "-1"
    from_port  = 0
    to_port    = 0
    cidr_block = aws_vpc.main.cidr_block
  }
  ingress {
    rule_no    = 110
    action     = "allow"
    protocol   = "tcp"
    from_port  = 80
    to_port    = 80
    cidr_block = var.my_ip
  }
  ingress {
    rule_no    = 120
    action     = "allow"
    protocol   = "tcp"
    from_port  = 1024
    to_port    = 65535
    cidr_block = "0.0.0.0/0"
  }
  egress {
    rule_no    = 100
    action     = "allow"
    protocol   = "-1"
    from_port  = 0
    to_port    = 0
    cidr_block = "0.0.0.0/0"
  }
}

# --- Roles: what the cluster, its machines and its disk driver may do

locals {
  roles = {
    cluster = {
      service  = "eks.amazonaws.com"
      policies = ["AmazonEKSClusterPolicy"]
    }
    node = {
      service  = "ec2.amazonaws.com"
      policies = ["AmazonEKSWorkerNodePolicy", "AmazonEKS_CNI_Policy", "AmazonEC2ContainerRegistryPullOnly"]
    }
    disks = {
      service  = "pods.eks.amazonaws.com"
      policies = ["service-role/AmazonEBSCSIDriverPolicy"]
    }
  }
  attachments = merge([
    for role, r in local.roles : { for p in r.policies : "${role}/${basename(p)}" => { role = role, policy = p } }
  ]...)
}

resource "aws_iam_role" "this" {
  for_each = local.roles
  name     = "${var.name}-${each.key}"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = each.value.service }
      Action    = each.key == "disks" ? ["sts:AssumeRole", "sts:TagSession"] : ["sts:AssumeRole"]
    }]
  })
}

resource "aws_iam_role_policy_attachment" "this" {
  for_each   = local.attachments
  role       = aws_iam_role.this[each.value.role].name
  policy_arn = "arn:aws:iam::aws:policy/${each.value.policy}"
}

# --- Cluster

resource "aws_eks_cluster" "main" {
  # checkov:skip=CKV_AWS_339:Checkov's list is older than this version. AWS reports 1.36 as in standard support
  # checkov:skip=CKV_AWS_37:Control plane logs cost money and this cluster lives for a few hours
  # checkov:skip=CKV_AWS_39:Argo CD on the laptop has to reach the API. Only this computer's address is allowed
  # checkov:skip=CKV_AWS_58:EKS already encrypts Secrets with a key owned by AWS
  name     = var.name
  role_arn = aws_iam_role.this["cluster"].arn
  version  = "1.36"

  access_config {
    authentication_mode                         = "API"
    bootstrap_cluster_creator_admin_permissions = true
  }

  upgrade_policy {
    support_type = "STANDARD" # never slide into paid extended support
  }

  vpc_config {
    subnet_ids              = aws_subnet.public[*].id
    endpoint_private_access = true
    endpoint_public_access  = true
    public_access_cidrs     = [var.my_ip]
  }

  depends_on = [aws_iam_role_policy_attachment.this, aws_route_table_association.public]
}

resource "aws_eks_addon" "network" {
  cluster_name                = aws_eks_cluster.main.name
  addon_name                  = "vpc-cni"
  configuration_values        = jsonencode({ enableNetworkPolicy = "true" })
  resolve_conflicts_on_create = "OVERWRITE"
}

resource "aws_eks_node_group" "main" {
  cluster_name    = aws_eks_cluster.main.name
  node_group_name = "main"
  node_role_arn   = aws_iam_role.this["node"].arn
  subnet_ids      = aws_subnet.public[*].id
  instance_types  = ["t3.small"] # allowed on the free plan
  disk_size       = 20

  scaling_config {
    min_size     = 2
    desired_size = 2
    max_size     = 2
  }

  depends_on = [aws_eks_addon.network]
}

resource "aws_eks_addon" "extra" {
  for_each                    = toset(["eks-pod-identity-agent", "metrics-server", "aws-ebs-csi-driver"])
  cluster_name                = aws_eks_cluster.main.name
  addon_name                  = each.key
  resolve_conflicts_on_create = "OVERWRITE"
  depends_on                  = [aws_eks_node_group.main, aws_eks_pod_identity_association.disks]
}

resource "aws_eks_pod_identity_association" "disks" {
  cluster_name    = aws_eks_cluster.main.name
  namespace       = "kube-system"
  service_account = "ebs-csi-controller-sa"
  role_arn        = aws_iam_role.this["disks"].arn
}

output "endpoint" {
  value = aws_eks_cluster.main.endpoint
}

output "certificate" {
  value = aws_eks_cluster.main.certificate_authority[0].data
}
