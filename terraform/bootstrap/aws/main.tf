# Run once per AWS account by an administrator (see docs/SETUP.md). Creates the
# keyless GitHub trust, the state bucket and every IAM role, so that no CI
# identity can create or change IAM roles.

variable "github_repository" {
  description = "owner/name of the repository trusted to deploy"
  type        = string
  default     = "robertncl/multicloud"
}

variable "cluster_name" {
  type    = string
  default = "multicloud-cluster"
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "environments" {
  description = "Environments hosted in this account. Prefer a separate account for production"
  type        = set(string)
  default     = ["development", "staging", "production"]
}

variable "state_bucket_name" {
  description = "Globally unique name for the Terraform state bucket"
  type        = string
}

provider "aws" {
  region = var.region
  default_tags {
    tags = { Project = var.cluster_name, ManagedBy = "terraform-bootstrap" }
  }
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

locals {
  account   = data.aws_caller_identity.current.account_id
  partition = data.aws_partition.current.partition

  # Three separate CI identities per environment: read, change, deploy the app.
  ci = {
    for pair in setproduct(["tf-plan", "tf-apply", "app"], var.environments) :
    "${pair[0]}-${pair[1]}" => { kind = pair[0], env = pair[1] }
  }

  service_roles = {
    for pair in setproduct(keys(local.service_role_kinds), var.environments) :
    "${pair[0]}-${pair[1]}" => merge(local.service_role_kinds[pair[0]], { kind = pair[0], env = pair[1] })
  }
  service_role_kinds = {
    cluster = {
      principal = "eks.amazonaws.com"
      actions   = ["sts:AssumeRole"]
      policies  = ["AmazonEKSClusterPolicy"]
    }
    node = {
      principal = "ec2.amazonaws.com"
      actions   = ["sts:AssumeRole"]
      policies  = ["AmazonEKSWorkerNodePolicy", "AmazonEC2ContainerRegistryPullOnly"]
    }
    cni = {
      principal = "pods.eks.amazonaws.com"
      actions   = ["sts:AssumeRole", "sts:TagSession"]
      policies  = ["AmazonEKS_CNI_Policy"]
    }
    flow-logs = {
      principal = "vpc-flow-logs.amazonaws.com"
      actions   = ["sts:AssumeRole"]
      policies  = []
    }
  }
  service_role_policies = merge([
    for key, role in local.service_roles : {
      for policy in role.policies : "${key}/${policy}" => { role = key, policy = policy }
    }
  ]...)
}

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

######## Service roles used by EKS itself

resource "aws_iam_role" "service" {
  for_each = local.service_roles

  name = "${var.cluster_name}-${each.value.env}-${each.value.kind}"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = each.value.actions
      Principal = { Service = each.value.principal }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "service" {
  for_each = local.service_role_policies

  role       = aws_iam_role.service[each.value.role].name
  policy_arn = "arn:${local.partition}:iam::aws:policy/${each.value.policy}"
}

resource "aws_iam_role_policy" "flow_logs" {
  for_each = var.environments

  name = "write-flow-logs"
  role = aws_iam_role.service["flow-logs-${each.value}"].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams", "logs:DescribeLogGroups"]
      Resource = "arn:${local.partition}:logs:${var.region}:${local.account}:log-group:/aws/vpc/${var.cluster_name}-${each.value}-eks/*"
    }]
  })
}

######## CI roles, assumable only from the matching GitHub environment

data "aws_iam_policy_document" "ci_trust" {
  for_each = local.ci

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${var.github_repository}:environment:${each.value.kind}-eks-${each.value.env}"]
    }
  }
}

resource "aws_iam_role" "ci" {
  for_each = local.ci

  name                 = "${var.cluster_name}-${each.value.env}-github-${each.value.kind}"
  assume_role_policy   = data.aws_iam_policy_document.ci_trust[each.key].json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "app" {
  for_each = var.environments

  statement {
    actions   = ["eks:DescribeCluster"]
    resources = ["arn:${local.partition}:eks:${var.region}:${local.account}:cluster/${var.cluster_name}-${each.value}-eks"]
  }
}

resource "aws_iam_role_policy" "app" {
  for_each = var.environments

  name   = "get-kubeconfig"
  role   = aws_iam_role.ci["app-${each.value}"].id
  policy = data.aws_iam_policy_document.app[each.value].json
}

data "aws_iam_policy_document" "read" {
  for_each = var.environments

  statement {
    sid = "DescribeInfrastructure"
    actions = [
      "ec2:Describe*",
      "eks:Describe*",
      "eks:List*",
      "kms:DescribeKey",
      "kms:GetKeyPolicy",
      "kms:GetKeyRotationStatus",
      "kms:ListAliases",
      "kms:ListResourceTags",
      "logs:DescribeLogGroups",
      "logs:ListTagsForResource",
    ]
    resources = ["*"]
  }

  statement {
    sid       = "ReadState"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.state.arn}/${each.value}/*"]
  }

  # Unrestricted by prefix: Terraform needs a clean "not found" for missing
  # state. This exposes object names only.
  statement {
    sid       = "ListState"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.state.arn]
  }

  statement {
    sid       = "DecryptState"
    actions   = ["kms:Decrypt"]
    resources = [aws_kms_key.state.arn]
  }
}

data "aws_iam_policy_document" "change" {
  for_each = var.environments

  statement {
    sid       = "WriteState"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.state.arn}/${each.value}/*"]
  }

  statement {
    sid       = "EncryptState"
    actions   = ["kms:GenerateDataKey"]
    resources = [aws_kms_key.state.arn]
  }

  statement {
    sid     = "ManageThisCluster"
    actions = ["eks:*"]
    resources = [
      for type in ["cluster", "nodegroup", "addon", "access-entry", "podidentityassociation"] :
      "arn:${local.partition}:eks:${var.region}:${local.account}:${type}/${var.cluster_name}-${each.value}-eks${type == "cluster" ? "" : "/*"}"
    ]
  }

  # EC2 networking has little resource-level control at creation time, so this
  # is limited to the actions Terraform needs, in one region.
  statement {
    sid = "ManageNetwork"
    actions = [
      "ec2:AllocateAddress", "ec2:ReleaseAddress", "ec2:AssociateAddress", "ec2:DisassociateAddress",
      "ec2:CreateVpc", "ec2:DeleteVpc", "ec2:ModifyVpcAttribute",
      "ec2:CreateSubnet", "ec2:DeleteSubnet", "ec2:ModifySubnetAttribute",
      "ec2:CreateInternetGateway", "ec2:DeleteInternetGateway",
      "ec2:AttachInternetGateway", "ec2:DetachInternetGateway",
      "ec2:CreateNatGateway", "ec2:DeleteNatGateway",
      "ec2:CreateRouteTable", "ec2:DeleteRouteTable", "ec2:CreateRoute", "ec2:ReplaceRoute", "ec2:DeleteRoute",
      "ec2:AssociateRouteTable", "ec2:DisassociateRouteTable",
      "ec2:RevokeSecurityGroupIngress", "ec2:RevokeSecurityGroupEgress",
      "ec2:CreateFlowLogs", "ec2:DeleteFlowLogs",
      "ec2:CreateLaunchTemplate", "ec2:CreateLaunchTemplateVersion", "ec2:ModifyLaunchTemplate",
      "ec2:DeleteLaunchTemplate", "ec2:DeleteLaunchTemplateVersions", "ec2:RunInstances",
      "ec2:CreateTags", "ec2:DeleteTags",
    ]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = [var.region]
    }
  }

  statement {
    sid       = "CreateTaggedKey"
    actions   = ["kms:CreateKey", "kms:TagResource"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/Project"
      values   = [var.cluster_name]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/Environment"
      values   = [each.value]
    }
  }

  statement {
    sid = "ManageOwnKey"
    actions = [
      "kms:PutKeyPolicy", "kms:EnableKeyRotation", "kms:UpdateKeyDescription", "kms:ScheduleKeyDeletion",
      "kms:CreateAlias", "kms:DeleteAlias", "kms:UpdateAlias", "kms:CreateGrant",
    ]
    resources = ["arn:${local.partition}:kms:${var.region}:${local.account}:key/*"]
    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Project"
      values   = [var.cluster_name]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Environment"
      values   = [each.value]
    }
  }

  statement {
    sid       = "ManageOwnAlias"
    actions   = ["kms:CreateAlias", "kms:DeleteAlias", "kms:UpdateAlias"]
    resources = ["arn:${local.partition}:kms:${var.region}:${local.account}:alias/${var.cluster_name}-${each.value}-eks"]
  }

  statement {
    sid = "ManageLogGroups"
    actions = [
      "logs:CreateLogGroup", "logs:DeleteLogGroup", "logs:PutRetentionPolicy",
      "logs:AssociateKmsKey", "logs:TagResource", "logs:UntagResource",
    ]
    resources = [
      "arn:${local.partition}:logs:${var.region}:${local.account}:log-group:/aws/eks/${var.cluster_name}-${each.value}-eks/*",
      "arn:${local.partition}:logs:${var.region}:${local.account}:log-group:/aws/vpc/${var.cluster_name}-${each.value}-eks/*",
    ]
  }

  # Use the roles created here, but never create or modify roles.
  statement {
    sid       = "UseServiceRoles"
    actions   = ["iam:GetRole", "iam:PassRole", "iam:ListAttachedRolePolicies"]
    resources = [for kind in keys(local.service_role_kinds) : aws_iam_role.service["${kind}-${each.value}"].arn]
  }

  statement {
    sid       = "EksServiceLinkedRoles"
    actions   = ["iam:CreateServiceLinkedRole", "iam:GetRole"]
    resources = ["arn:${local.partition}:iam::${local.account}:role/aws-service-role/*"]
    condition {
      test     = "StringEqualsIfExists"
      variable = "iam:AWSServiceName"
      values   = ["eks.amazonaws.com", "eks-nodegroup.amazonaws.com", "autoscaling.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "read" {
  for_each = { for key, role in local.ci : key => role if role.kind != "app" }

  name   = "read"
  role   = aws_iam_role.ci[each.key].id
  policy = data.aws_iam_policy_document.read[each.value.env].json
}

resource "aws_iam_role_policy" "change" {
  for_each = var.environments

  name   = "change"
  role   = aws_iam_role.ci["tf-apply-${each.value}"].id
  policy = data.aws_iam_policy_document.change[each.value].json
}

######## Terraform state

resource "aws_kms_key" "state" {
  description             = "${var.cluster_name} Terraform state"
  enable_key_rotation     = true
  deletion_window_in_days = 30
}

resource "aws_s3_bucket" "state" {
  bucket = var.state_bucket_name

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    bucket_key_enabled = true
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.state.arn
    }
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "TlsOnly"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })

  depends_on = [aws_s3_bucket_public_access_block.state]
}

output "github_environment_variables" {
  description = "Variables to set on each GitHub environment"
  value = {
    for key, role in local.ci : "${role.kind}-eks-${role.env}" => merge(
      { AWS_ROLE_ARN = aws_iam_role.ci[key].arn, AWS_REGION = var.region },
      role.kind == "app" ? {} : {
        TF_STATE_BUCKET              = aws_s3_bucket.state.id
        TF_VAR_CLUSTER_ROLE_ARN      = aws_iam_role.service["cluster-${role.env}"].arn
        TF_VAR_NODE_ROLE_ARN         = aws_iam_role.service["node-${role.env}"].arn
        TF_VAR_CNI_ROLE_ARN          = aws_iam_role.service["cni-${role.env}"].arn
        TF_VAR_FLOW_LOGS_ROLE_ARN    = aws_iam_role.service["flow-logs-${role.env}"].arn
        TF_VAR_APP_DEPLOYER_ROLE_ARN = aws_iam_role.ci["app-${role.env}"].arn
      }
    )
  }
}
