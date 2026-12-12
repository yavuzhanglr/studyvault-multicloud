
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
      values   = ["sts.amazonaws.com"]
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
  statement {
    sid       = "TerraformStateBucketList"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = ["arn:aws:s3:::studyvault-tfstate-c1c04c99"]
  }

  # Read and update only the Terraform state files.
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

  # Native S3 Terraform lock files.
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
  # S3: Manage StudyVault bucket configuration.
  # Read access is limited to bucket-level configuration.
  # No access to uploaded object contents is granted here.
  # -------------------------------------------------------

  statement {
    sid    = "ManageStudyVaultStorage"
    effect = "Allow"

    actions = [
      "s3:Get*",
      "s3:ListBucket",
      "s3:CreateBucket",
      "s3:PutBucketTagging",
      "s3:PutBucketCORS",
      "s3:PutBucketPublicAccessBlock",
      "s3:PutEncryptionConfiguration",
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
      "dynamodb:UpdateTimeToLive",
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
    sid     = "ManageStudyVaultLambdas"
    effect  = "Allow"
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
    sid     = "ManageStudyVaultApiGateway"
    effect  = "Allow"
    actions = ["apigateway:*"]
    resources = [
      "arn:aws:apigateway:${var.aws_region}::/apis*"
    ]
  }

  # -------------------------------------------------------
  # IAM: Read existing StudyVault Lambda execution roles.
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
    sid     = "ReadIamIdentityProvider"
    effect  = "Allow"
    actions = ["iam:GetOpenIDConnectProvider"]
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
    sid     = "PassStudyVaultLambdaRoles"
    effect  = "Allow"
    actions = ["iam:PassRole"]
    resources = [
      "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/studyvault-api-lambda-role",
      "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/studyvault-processor-lambda-role"
    ]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["lambda.amazonaws.com"]
    }
  }

  # -------------------------------------------------------
  # Secrets Manager: inspect encryption secret metadata.
  # Does NOT permit retrieving the encryption key.
  # -------------------------------------------------------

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
