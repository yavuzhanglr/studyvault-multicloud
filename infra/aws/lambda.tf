
resource "aws_lambda_function" "file_processor" {
  function_name = "studyvault-file-processor"
  role          = aws_iam_role.processor_lambda.arn

  runtime = "python3.12"
  handler = "handler.lambda_handler"

  filename         = "${path.module}/../../backend/dist/processor.zip"
  source_code_hash = filebase64sha256("${path.module}/../../backend/dist/processor.zip")

  memory_size = 128
  timeout     = 30

  environment {
    variables = {
      TASKS_TABLE = aws_dynamodb_table.studyvault.name
    }
  }

  depends_on = [
    aws_iam_role_policy.processor_lambda,
    aws_iam_role_policy_attachment.processor_logs
  ]
}

resource "aws_lambda_permission" "allow_s3_invoke_processor" {
  statement_id  = "AllowS3InvokeFileProcessor"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.file_processor.function_name
  principal     = "s3.amazonaws.com"
  source_arn    = aws_s3_bucket.uploads.arn
}

resource "aws_s3_bucket_notification" "uploads" {
  bucket = aws_s3_bucket.uploads.id

  lambda_function {
    lambda_function_arn = aws_lambda_function.file_processor.arn
    events              = ["s3:ObjectCreated:Put"]
    filter_prefix       = "uploads/"
  }

  depends_on = [
    aws_lambda_permission.allow_s3_invoke_processor
  ]
}
