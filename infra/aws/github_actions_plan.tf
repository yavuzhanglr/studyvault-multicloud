
# =========================================================
# AWS GitHub Actions pull-request planning role
# =========================================================

data "aws_iam_policy_document" "github_actions_plan_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github_actions.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values = [
        "repo:yavuzhanglr@80209192/studyvault-multicloud@1492764023:pull_request"
      ]
    }
  }
}

resource "aws_iam_role" "github_actions_plan" {
  name                 = "studyvault-github-actions-plan-role"
  description          = "Read-only Terraform planning role for StudyVault pull requests"
  assume_role_policy   = data.aws_iam_policy_document.github_actions_plan_trust.json
  max_session_duration = 3600

  tags = {
    Project   = "StudyVault"
    ManagedBy = "Terraform"
    Purpose   = "Pull request Terraform plans"
  }
}

# =========================================================
# PR Terraform planning permissions
# =========================================================

data "aws_iam_policy_document" "github_actions_plan_permissions" {

  # Read both Terraform state files.
  statement {
    sid     = "ReadTerraformState"
    effect  = "Allow"
    actions = ["s3:GetObject"]
    resources = [
      "arn:aws:s3:::studyvault-tfstate-c1c04c99/studyvault/aws/terraform.tfstate",
      "arn:aws:s3:::studyvault-tfstate-c1c04c99/studyvault/azure/terraform.tfstate"
    ]
  }

  # Manage state lock files only; never write the state files.
  statement {
    sid    = "ManageTerraformLocks"
    effect = "Allow"

    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject"
    ]

    resources = [
      "arn:aws:s3:::studyvault-tfstate-c1c04c99/studyvault/aws/terraform.tfstate.tflock",
      "arn:aws:s3:::studyvault-tfstate-c1c04c99/studyvault/azure/terraform.tfstate.tflock"
    ]
  }

  statement {
    sid    = "ReadTerraformStateBucket"
    effect = "Allow"

    actions = [
      "s3:GetBucketLocation",
      "s3:ListBucket"
    ]

    resources = [
      "arn:aws:s3:::studyvault-tfstate-c1c04c99"
    ]
  }

  # Read bucket-level configuration for the StudyVault uploads bucket.
  # The bucket ARN deliberately does not grant object-level access.
  statement {
    sid    = "ReadStudyVaultStorage"
    effect = "Allow"

    actions = [
      "s3:Get*",
      "s3:ListBucket"
    ]

    resources = [
      "arn:aws:s3:::studyvault-uploads-*"
    ]
  }

  # Read DynamoDB table configuration and metadata.
  statement {
    sid    = "ReadStudyVaultDatabase"
    effect = "Allow"

    actions = [
      "dynamodb:DescribeTable",
      "dynamodb:DescribeContinuousBackups",
      "dynamodb:DescribeTimeToLive",
      "dynamodb:ListTagsOfResource"
    ]

    resources = [
      aws_dynamodb_table.studyvault.arn
    ]
  }

  # Read Lambda function configuration and deployment metadata.
  # No permission to update, invoke, or delete Lambda functions.
  statement {
    sid    = "ReadStudyVaultLambdas"
    effect = "Allow"

    actions = [
      "lambda:GetFunction",
      "lambda:GetFunctionConfiguration",
      "lambda:GetFunctionCodeSigningConfig",
      "lambda:GetFunctionConcurrency",
      "lambda:GetPolicy",
      "lambda:ListTags",
      "lambda:ListVersionsByFunction"
    ]

    resources = [
      "arn:aws:lambda:${var.aws_region}:${data.aws_caller_identity.current.account_id}:function:studyvault-*"
    ]
  }

  statement {
    sid       = "ListLambdaFunctions"
    effect    = "Allow"
    actions   = ["lambda:ListFunctions"]
    resources = ["*"]
  }

  # Read API Gateway configuration.
  statement {
    sid     = "ReadStudyVaultApiGateway"
    effect  = "Allow"
    actions = ["apigateway:GET"]
    resources = [
      "arn:aws:apigateway:${var.aws_region}::/apis/*"
    ]
  }

  # Read StudyVault IAM roles and their inline/attached policies.
  statement {
    sid    = "ReadStudyVaultIamRoles"
    effect = "Allow"

    actions = [
      "iam:GetRole",
      "iam:GetRolePolicy",
      "iam:ListAttachedRolePolicies",
      "iam:ListRolePolicies",
      "iam:ListRoleTags"
    ]

    resources = [
      "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/studyvault-*"
    ]
  }

  # Read the AWS-managed Lambda logging policy.
  statement {
    sid    = "ReadLambdaLoggingPolicy"
    effect = "Allow"

    actions = [
      "iam:GetPolicy",
      "iam:GetPolicyVersion"
    ]

    resources = [
      "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
    ]
  }

  # Read the GitHub Actions OIDC provider.
  statement {
    sid       = "ReadGithubOidcProvider"
    effect    = "Allow"
    actions   = ["iam:GetOpenIDConnectProvider"]
    resources = [aws_iam_openid_connect_provider.github_actions.arn]
  }

  statement {
    sid    = "ListIamResources"
    effect = "Allow"

    actions = [
      "iam:ListRoles",
      "iam:ListOpenIDConnectProviders"
    ]

    resources = ["*"]
  }

  # Inspect secret metadata and resource policy.
  # Deliberately excludes secretsmanager:GetSecretValue.
  statement {
    sid    = "DescribeTaskEncryptionSecret"
    effect = "Allow"

    actions = [
      "secretsmanager:DescribeSecret",
      "secretsmanager:GetResourcePolicy"
    ]

    resources = [
      aws_secretsmanager_secret.task_encryption.arn
    ]
  }

  statement {
    sid       = "IdentifyAwsAccount"
    effect    = "Allow"
    actions   = ["sts:GetCallerIdentity"]
    resources = ["*"]
  }

  statement {
    sid       = "DescribeAwsRegions"
    effect    = "Allow"
    actions   = ["ec2:DescribeRegions"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "github_actions_plan" {
  name   = "studyvault-github-actions-plan-permissions"
  role   = aws_iam_role.github_actions_plan.id
  policy = data.aws_iam_policy_document.github_actions_plan_permissions.json
}

# =========================================================
# Output
# =========================================================

output "github_actions_plan_role_arn" {
  description = "Read-only AWS role for GitHub Actions pull-request Terraform plans"
  value       = aws_iam_role.github_actions_plan.arn
}
