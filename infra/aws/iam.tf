
# Lambda trust policy
data "aws_iam_policy_document" "lambda_assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

# API Lambda execution role
resource "aws_iam_role" "api_lambda" {
  name               = "studyvault-api-lambda-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume_role.json
}

# API Lambda permissions
data "aws_iam_policy_document" "api_lambda" {
  # DynamoDB access
  statement {
    effect = "Allow"

    actions = [
      "dynamodb:GetItem",
      "dynamodb:PutItem",
      "dynamodb:UpdateItem",
      "dynamodb:DeleteItem",
      "dynamodb:Query"
    ]

    resources = [aws_dynamodb_table.studyvault.arn]
  }

  # S3 upload access
  statement {
    effect = "Allow"

    actions = [
      "s3:PutObject"
    ]

    resources = ["${aws_s3_bucket.uploads.arn}/uploads/*"]
  }

  # Retrieve task encryption key
  statement {
    effect = "Allow"

    actions = [
      "secretsmanager:GetSecretValue"
    ]

    resources = [
      aws_secretsmanager_secret.task_encryption.arn
    ]
  }
}

resource "aws_iam_role_policy" "api_lambda" {
  name   = "studyvault-api-permissions"
  role   = aws_iam_role.api_lambda.id
  policy = data.aws_iam_policy_document.api_lambda.json
}

# Processor Lambda execution role
resource "aws_iam_role" "processor_lambda" {
  name               = "studyvault-processor-lambda-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume_role.json
}

# Processor Lambda permissions
data "aws_iam_policy_document" "processor_lambda" {
  statement {
    effect = "Allow"

    actions = [
      "s3:GetObject"
    ]

    resources = ["${aws_s3_bucket.uploads.arn}/uploads/*"]
  }

  statement {
    effect = "Allow"

    actions = [
      "dynamodb:UpdateItem"
    ]

    resources = [aws_dynamodb_table.studyvault.arn]
  }
}

resource "aws_iam_role_policy" "processor_lambda" {
  name   = "studyvault-processor-permissions"
  role   = aws_iam_role.processor_lambda.id
  policy = data.aws_iam_policy_document.processor_lambda.json
}

# CloudWatch logging permissions for both functions
resource "aws_iam_role_policy_attachment" "api_logs" {
  role       = aws_iam_role.api_lambda.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy_attachment" "processor_logs" {
  role       = aws_iam_role.processor_lambda.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}
