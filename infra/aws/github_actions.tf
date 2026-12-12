
data "aws_caller_identity" "current" {}

# ---------------------------------------------------------
# 1. GitHub Actions OIDC identity provider
# ---------------------------------------------------------

resource "aws_iam_openid_connect_provider" "github_actions" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]

  thumbprint_list = [
    "6938fd4d98bab03faadb97b34396831e3780aea1"
  ]

  tags = {
    Project   = "StudyVault"
    ManagedBy = "Terraform"
  }
}

# ---------------------------------------------------------
# 2. Trust policy: only this repository's main branch
# ---------------------------------------------------------

data "aws_iam_policy_document" "github_actions_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type = "Federated"

      identifiers = [
        aws_iam_openid_connect_provider.github_actions.arn
      ]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"

      values = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"

      values = [
        "repo:yavuzhanglr@80209192/studyvault-multicloud@1492764023:ref:refs/heads/main"
      ]
    }
  }
}

resource "aws_iam_role" "github_actions" {
  name                 = "studyvault-github-actions-role"
  description          = "GitHub Actions deployment role for StudyVault"
  assume_role_policy   = data.aws_iam_policy_document.github_actions_trust.json
  max_session_duration = 3600

  tags = {
    Project   = "StudyVault"
    ManagedBy = "Terraform"
  }
}

# ---------------------------------------------------------
# 3. Permissions for GitHub Actions
# ---------------------------------------------------------

data "aws_iam_policy_document" "github_actions_permissions" {

  # Terraform state bucket metadata.
  statement {
    sid    = "TerraformStateBucketMetadata"
    effect = "Allow"

    actions = [
      "s3:GetBucketLocation",
      "s3:GetBucketVersioning"
    ]

    resources = [
      "arn:aws:s3:::studyvault-tfstate-c1c04c99"
    ]
  }

  # Terraform backend needs to list the state bucket.
  # Object-level access remains restricted below.
  statement {
    sid       = "TerraformStateBucketList"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = ["arn:aws:s3:::studyvault-tfstate-c1c04c99"]
  }

  # Read and update only the AWS Terraform state.
  # Deleting the state file is deliberately not allowed.
  statement {
    sid    = "TerraformStateObjects"
    effect = "Allow"

    actions = [
      "s3:GetObject",
      "s3:PutObject"
    ]

    resources = [
      "arn:aws:s3:::studyvault-tfstate-c1c04c99/studyvault/aws/terraform.tfstate",
      "arn:aws:s3:::studyvault-tfstate-c1c04c99/studyvault/azure/terraform.tfstate"
    ]
  }

  # Native S3 Terraform lock file.
  # DeleteObject is necessary to release the state lock.
  statement {
    sid    = "TerraformLockFile"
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

  # -------------------------------------------------------
  # S3: Manage bucket configuration, not uploaded objects.
  # -------------------------------------------------------

  statement {
    sid    = "ManageStudyVaultStorage"
    effect = "Allow"

    actions = [
      "s3:CreateBucket",
      "s3:GetBucketLocation",
      "s3:ListBucket",
      "s3:GetBucketAcl",
      "s3:GetBucketTagging",
      "s3:PutBucketTagging",
      "s3:GetBucketCORS",
      "s3:PutBucketCORS",
      "s3:GetBucketPublicAccessBlock",
      "s3:PutBucketPublicAccessBlock",
      "s3:GetEncryptionConfiguration",
      "s3:PutEncryptionConfiguration",
      "s3:GetBucketNotification",
      "s3:PutBucketNotification"
    ]

    resources = [
      "arn:aws:s3:::studyvault-uploads-*"
    ]
  }

  # -------------------------------------------------------
  # DynamoDB: Manage table configuration, not user records.
  # -------------------------------------------------------

  statement {
    sid    = "ManageStudyVaultDatabase"
    effect = "Allow"

    actions = [
      "dynamodb:CreateTable",
      "dynamodb:DescribeTable",
      "dynamodb:UpdateTable",
      "dynamodb:DescribeContinuousBackups",
      "dynamodb:DescribeTimeToLive",
      "dynamodb:ListTagsOfResource",
      "dynamodb:TagResource",
      "dynamodb:UntagResource"
    ]

    resources = [
      "arn:aws:dynamodb:${var.aws_region}:${data.aws_caller_identity.current.account_id}:table/studyvault-data"
    ]
  }

  statement {
    sid       = "ListDynamoDBTables"
    effect    = "Allow"
    actions   = ["dynamodb:ListTables"]
    resources = ["*"]
  }

  # -------------------------------------------------------
  # Lambda: Deploy StudyVault functions.
  # -------------------------------------------------------

  statement {
    sid    = "ManageStudyVaultLambdas"
    effect = "Allow"

    actions = ["lambda:*"]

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

  # -------------------------------------------------------
  # API Gateway: Manage StudyVault HTTP API.
  # -------------------------------------------------------

  statement {
    sid    = "ManageStudyVaultApiGateway"
    effect = "Allow"

    actions = ["apigateway:*"]

    resources = [
      "arn:aws:apigateway:${var.aws_region}::/apis*"
    ]
  }

  # -------------------------------------------------------
  # IAM: Read existing StudyVault Lambda execution roles.
  # GitHub Actions cannot modify IAM roles or policies.
  # -------------------------------------------------------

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

  # Read the AWS-managed Lambda logging policy
  # attached to the existing execution roles.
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

  statement {
    sid    = "ReadIamIdentityProvider"
    effect = "Allow"

    actions = [
      "iam:GetOpenIDConnectProvider"
    ]

    resources = [
      aws_iam_openid_connect_provider.github_actions.arn
    ]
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

  # Pass only the two existing Lambda execution roles,
  # and only to the Lambda service.
  statement {
    sid    = "PassStudyVaultLambdaRoles"
    effect = "Allow"

    actions = [
      "iam:PassRole"
    ]

    resources = [
      "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/studyvault-api-lambda-role",
      "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/studyvault-processor-lambda-role"
    ]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"

      values = ["lambda.amazonaws.com"]
    }
  }

  # -------------------------------------------------------
  # AWS provider account and region discovery.
  # -------------------------------------------------------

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

resource "aws_iam_role_policy" "github_actions" {
  name   = "studyvault-github-actions-permissions"
  role   = aws_iam_role.github_actions.id
  policy = data.aws_iam_policy_document.github_actions_permissions.json
}

# ---------------------------------------------------------
# 4. Output
# ---------------------------------------------------------

output "github_actions_role_arn" {
  description = "IAM role assumed by GitHub Actions through OIDC"
  value       = aws_iam_role.github_actions.arn
}
