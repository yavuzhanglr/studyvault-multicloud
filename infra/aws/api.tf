
variable "studyvault_entra_tenant_id" {
  description = "Microsoft Entra tenant ID"
  type        = string
}

variable "studyvault_entra_api_client_id" {
  description = "Microsoft Entra API application client ID"
  type        = string
}

variable "studyvault_frontend_origin" {
  description = "Frontend origin allowed to call the API"
  type        = string
  default     = "http://localhost:5173"
}

variable "studyvault_required_scope" {
  description = "Required delegated API permission"
  type        = string
  default     = "access_as_user"
}

# API Lambda
resource "aws_lambda_function" "api" {
  function_name = "studyvault-api"
  role          = aws_iam_role.api_lambda.arn

  runtime = "python3.12"
  handler = "handler.lambda_handler"

  filename         = "${path.module}/../../backend/dist/api.zip"
  source_code_hash = filebase64sha256("${path.module}/../../backend/dist/api.zip")

  memory_size = 256
  timeout     = 30

  environment {
    variables = {
      TASKS_TABLE                = aws_dynamodb_table.studyvault.name
      UPLOAD_BUCKET              = aws_s3_bucket.uploads.bucket
      TENANT_ID                  = var.studyvault_entra_tenant_id
      API_CLIENT_ID              = var.studyvault_entra_api_client_id
      REQUIRED_SCOPE             = var.studyvault_required_scope
      ALLOWED_ORIGIN             = var.studyvault_frontend_origin
      TASK_ENCRYPTION_SECRET_ARN = aws_secretsmanager_secret.task_encryption.arn
    }
  }
}

# HTTP API Gateway
resource "aws_apigatewayv2_api" "http" {
  name          = "studyvault-http-api"
  protocol_type = "HTTP"

  cors_configuration {
    allow_origins = [
      var.studyvault_frontend_origin,
      "http://localhost:5173"
    ]

    allow_methods = [
      "GET",
      "POST",
      "PATCH",
      "DELETE",
      "OPTIONS"
    ]

    allow_headers = [
      "authorization",
      "content-type"
    ]

    max_age = 300
  }
}

# Connect API Gateway to the Lambda
resource "aws_apigatewayv2_integration" "api_lambda" {
  api_id = aws_apigatewayv2_api.http.id

  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.api.invoke_arn
  integration_method     = "POST"
  payload_format_version = "2.0"
  timeout_milliseconds   = 30000
}

# API routes
resource "aws_apigatewayv2_route" "get_tasks" {
  api_id    = aws_apigatewayv2_api.http.id
  route_key = "GET /tasks"
  target    = "integrations/${aws_apigatewayv2_integration.api_lambda.id}"
}

resource "aws_apigatewayv2_route" "create_task" {
  api_id    = aws_apigatewayv2_api.http.id
  route_key = "POST /tasks"
  target    = "integrations/${aws_apigatewayv2_integration.api_lambda.id}"
}

resource "aws_apigatewayv2_route" "update_task" {
  api_id    = aws_apigatewayv2_api.http.id
  route_key = "PATCH /tasks/{id}"
  target    = "integrations/${aws_apigatewayv2_integration.api_lambda.id}"
}

resource "aws_apigatewayv2_route" "delete_task" {
  api_id    = aws_apigatewayv2_api.http.id
  route_key = "DELETE /tasks/{id}"
  target    = "integrations/${aws_apigatewayv2_integration.api_lambda.id}"
}

resource "aws_apigatewayv2_route" "create_upload_url" {
  api_id    = aws_apigatewayv2_api.http.id
  route_key = "POST /files/upload-url"
  target    = "integrations/${aws_apigatewayv2_integration.api_lambda.id}"
}

resource "aws_apigatewayv2_route" "get_files" {
  api_id    = aws_apigatewayv2_api.http.id
  route_key = "GET /files"
  target    = "integrations/${aws_apigatewayv2_integration.api_lambda.id}"
}

# Allow API Gateway to invoke the Lambda
resource "aws_lambda_permission" "allow_api_gateway" {
  statement_id  = "AllowAPIGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.api.function_name
  principal     = "apigateway.amazonaws.com"

  source_arn = "${aws_apigatewayv2_api.http.execution_arn}/*/*"
}

# Default stage with automatic deployment
resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.http.id
  name        = "$default"
  auto_deploy = true

  default_route_settings {
    throttling_burst_limit = 50
    throttling_rate_limit  = 25
  }
}

# Expose the API URL
output "api_base_url" {
  description = "StudyVault HTTP API endpoint"
  value       = aws_apigatewayv2_stage.default.invoke_url
}
