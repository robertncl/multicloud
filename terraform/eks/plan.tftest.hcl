# Plans against a mock provider: needs no credentials.
mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }
  mock_data "aws_availability_zones" {
    defaults = {
      names = ["us-east-1a", "us-east-1b"]
    }
  }
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{}"
    }
  }
}

variables {
  cluster_role_arn      = "arn:aws:iam::123456789012:role/cluster"
  node_role_arn         = "arn:aws:iam::123456789012:role/node"
  cni_role_arn          = "arn:aws:iam::123456789012:role/cni"
  flow_logs_role_arn    = "arn:aws:iam::123456789012:role/flow-logs"
  app_deployer_role_arn = "arn:aws:iam::123456789012:role/app"
  admin_principal_arns  = ["arn:aws:iam::123456789012:role/admin"]
}

run "api_is_private_by_default" {
  command = plan

  assert {
    condition     = !aws_eks_cluster.eks.vpc_config[0].endpoint_public_access
    error_message = "The Kubernetes API must be private when no CIDRs are given."
  }
}

run "api_can_be_limited_to_known_networks" {
  command = plan

  variables {
    api_authorized_cidrs = ["203.0.113.0/24"]
  }
}

run "api_cannot_be_opened_to_the_internet" {
  command = plan

  variables {
    api_authorized_cidrs = ["0.0.0.0/0"]
  }

  expect_failures = [var.api_authorized_cidrs]
}
