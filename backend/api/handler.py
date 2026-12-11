
import base64
import json
import logging
import os
import re
import uuid
from datetime import datetime, timezone
from urllib.parse import quote

import boto3
import jwt
from boto3.dynamodb.conditions import Key
from botocore.exceptions import ClientError
from jwt import PyJWKClient
from jwt.exceptions import InvalidTokenError, PyJWTError


# ---------------------------------------------------------
# Logging
# ---------------------------------------------------------

logger = logging.getLogger()
logger.setLevel(logging.INFO)


# ---------------------------------------------------------
# AWS resources and configuration
# ---------------------------------------------------------

dynamodb = boto3.resource("dynamodb")
s3 = boto3.client("s3")

TASKS_TABLE = os.environ["TASKS_TABLE"]
UPLOAD_BUCKET = os.environ["UPLOAD_BUCKET"]

table = dynamodb.Table(TASKS_TABLE)


# ---------------------------------------------------------
# Microsoft Entra configuration
# ---------------------------------------------------------

TENANT_ID = os.environ["TENANT_ID"].strip().lower()
API_CLIENT_ID = os.environ["API_CLIENT_ID"].strip()
REQUIRED_SCOPE = os.environ["REQUIRED_SCOPE"].strip()

# Your current Entra Application ID URI is api://<API_CLIENT_ID>.
# Override this environment variable if you change that URI.
API_APP_ID_URI = os.environ.get(
    "API_APP_ID_URI",
    f"api://{API_CLIENT_ID}"
).strip()

# Tenant-specific signing-key endpoints.
JWKS_CLIENTS = {
    "1.0": PyJWKClient(
        f"https://login.microsoftonline.com/"
        f"{TENANT_ID}/discovery/keys"
    ),
    "2.0": PyJWKClient(
        f"https://login.microsoftonline.com/"
        f"{TENANT_ID}/discovery/v2.0/keys"
    ),
}


# ---------------------------------------------------------
# Frontend configuration
# ---------------------------------------------------------

ALLOWED_ORIGIN = os.environ.get(
    "ALLOWED_ORIGIN",
    "*"
)


# ---------------------------------------------------------
# Upload configuration
# ---------------------------------------------------------

ALLOWED_CONTENT_TYPES = {
    "application/pdf",
    "text/plain",
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    "application/vnd.openxmlformats-officedocument.presentationml.presentation",
}

MAX_FILE_SIZE = 20 * 1024 * 1024  # 20 MB


# ---------------------------------------------------------
# HTTP response helper
# ---------------------------------------------------------

def response(status_code, body):
    """Create an API Gateway HTTP API response."""

    return {
        "statusCode": status_code,
        "headers": {
            "Content-Type": "application/json",
            "Access-Control-Allow-Origin": ALLOWED_ORIGIN,
            "Access-Control-Allow-Headers": "Authorization,Content-Type",
            "Access-Control-Allow-Methods": "GET,POST,PATCH,DELETE,OPTIONS",
        },
        "body": json.dumps(body, default=str),
    }


# ---------------------------------------------------------
# Microsoft Entra authentication
# ---------------------------------------------------------

def authenticate(event):
    """
    Validate a Microsoft Entra delegated access token.

    Supports Entra v1.0 and v2.0 token formats while enforcing:
    - The configured tenant
    - The expected token issuer
    - The API audience
    - The RS256 signature
    - Token expiration
    - The required delegated API scope
    """

    headers = event.get("headers") or {}

    authorization = (
        headers.get("authorization")
        or headers.get("Authorization")
        or ""
    )

    if not authorization.startswith("Bearer "):
        raise PermissionError("Missing bearer token")

    token = authorization.split(" ", 1)[1].strip()

    if not token:
        raise PermissionError("Missing bearer token")

    # Decode claims without trusting them yet.
    # These values are used only to select the appropriate
    # tenant-specific validation configuration.
    unverified_claims = jwt.decode(
        token,
        options={
            "verify_signature": False,
            "verify_exp": False,
            "verify_aud": False,
            "verify_iss": False,
        },
    )

    token_version = unverified_claims.get("ver")
    token_tenant = str(
        unverified_claims.get("tid", "")
    ).lower()

    token_issuer = unverified_claims.get("iss")
    token_audience = unverified_claims.get("aud")

    # Reject tokens from another tenant.
    if token_tenant != TENANT_ID:
        raise InvalidTokenError("Token tenant does not match")

    # Select validation rules based on the token version.
    if token_version == "2.0":
        expected_issuer = (
            f"https://login.microsoftonline.com/"
            f"{TENANT_ID}/v2.0"
        )

        jwks_client = JWKS_CLIENTS["2.0"]

        # Entra v2.0 access tokens use the API client ID as aud.
        allowed_audiences = [API_CLIENT_ID]

    elif token_version == "1.0":
        expected_issuer = (
            f"https://sts.windows.net/{TENANT_ID}/"
        )

        jwks_client = JWKS_CLIENTS["1.0"]

        # Entra v1.0 tokens may use either the API client ID
        # or the Application ID URI as their audience.
        allowed_audiences = [
            API_CLIENT_ID,
            API_APP_ID_URI,
        ]

    else:
        raise InvalidTokenError(
            "Unsupported Microsoft Entra token version"
        )

    logger.info(
        "Validating Entra token: version=%s issuer=%s audience=%s",
        token_version,
        token_issuer,
        token_audience,
    )

    logger.info(
        "Expected token issuer: %s",
        expected_issuer,
    )

    # Retrieve the public signing key using the token's key ID.
    signing_key = jwks_client.get_signing_key_from_jwt(token)

    # Verify the signature and all required security claims.
    claims = jwt.decode(
        token,
        signing_key.key,
        algorithms=["RS256"],
        audience=allowed_audiences,
        issuer=expected_issuer,
        options={
            "require": [
                "exp",
                "iss",
                "aud",
                "sub",
                "tid",
            ]
        },
    )

    # Enforce tenant membership again after cryptographic validation.
    if str(claims.get("tid", "")).lower() != TENANT_ID:
        raise InvalidTokenError("Token tenant does not match")

    # Verify the delegated permission requested by the frontend.
    granted_scopes = set(
        claims.get("scp", "").split()
    )

    if REQUIRED_SCOPE not in granted_scopes:
        raise PermissionError(
            "Required API scope is missing"
        )

    return claims


def get_user_id(claims):
    """Get a stable Microsoft Entra user identifier."""

    user_id = claims.get("oid") or claims.get("sub")

    if not user_id:
        raise PermissionError(
            "User identifier is missing"
        )

    return user_id


# ---------------------------------------------------------
# Request parsing
# ---------------------------------------------------------

def get_request_body(event):
    """Decode the incoming JSON request body."""

    body = event.get("body") or ""

    if event.get("isBase64Encoded"):
        body = base64.b64decode(body).decode("utf-8")

    if not body:
        return {}

    try:
        parsed_body = json.loads(body)
    except json.JSONDecodeError as error:
        raise ValueError("Invalid JSON request body") from error

    if not isinstance(parsed_body, dict):
        raise ValueError("Request body must be a JSON object")

    return parsed_body


def get_method_and_path(event):
    """Extract HTTP method and path from API Gateway HTTP API."""

    request_context = event.get("requestContext") or {}
    http = request_context.get("http") or {}

    method = http.get("method", "")
    path = event.get("rawPath", "")

    if path != "/":
        path = path.rstrip("/")

    return method.upper(), path


# ---------------------------------------------------------
# Task operations — DynamoDB
# ---------------------------------------------------------

def list_tasks(user_id):
    """List tasks belonging to the authenticated user."""

    result = table.query(
        KeyConditionExpression=(
            Key("PK").eq(f"USER#{user_id}")
            & Key("SK").begins_with("TASK#")
        )
    )

    return result.get("Items", [])


def create_task(user_id, body):
    """Create a new study task."""

    title = str(body.get("title", "")).strip()
    subject = str(body.get("subject", "")).strip()

    if not title:
        raise ValueError("Task title is required")

    if len(title) > 200:
        raise ValueError("Task title is too long")

    if len(subject) > 100:
        raise ValueError("Subject name is too long")

    task_id = str(uuid.uuid4())

    item = {
        "PK": f"USER#{user_id}",
        "SK": f"TASK#{task_id}",
        "taskId": task_id,
        "title": title,
        "subject": subject,
        "done": False,
        "createdAt": datetime.now(timezone.utc).isoformat(),
    }

    table.put_item(Item=item)

    return item


def update_task(user_id, task_id, body):
    """Update the completion status of a task."""

    if "done" not in body or not isinstance(body["done"], bool):
        raise ValueError(
            "A boolean 'done' value is required"
        )

    result = table.update_item(
        Key={
            "PK": f"USER#{user_id}",
            "SK": f"TASK#{task_id}",
        },
        UpdateExpression="SET #done = :done",
        ExpressionAttributeNames={
            "#done": "done",
        },
        ExpressionAttributeValues={
            ":done": body["done"],
        },
        ConditionExpression="attribute_exists(PK)",
        ReturnValues="ALL_NEW",
    )

    return result["Attributes"]


def delete_task(user_id, task_id):
    """Delete a task belonging to the authenticated user."""

    table.delete_item(
        Key={
            "PK": f"USER#{user_id}",
            "SK": f"TASK#{task_id}",
        },
        ConditionExpression="attribute_exists(PK)",
    )

    return {
        "message": "Task deleted successfully"
    }


# ---------------------------------------------------------
# File operations — S3 and DynamoDB
# ---------------------------------------------------------

def create_upload_url(user_id, body):
    """Create a presigned URL for a private S3 upload."""

    filename = str(body.get("filename", "")).strip()
    content_type = str(body.get("contentType", "")).strip()

    if not filename:
        raise ValueError("Filename is required")

    if len(filename) > 255:
        raise ValueError("Filename is too long")

    if content_type not in ALLOWED_CONTENT_TYPES:
        raise ValueError("Unsupported file type")

    # Sanitize the filename before using it in an S3 object key.
    safe_filename = re.sub(
        r"[^a-zA-Z0-9._-]",
        "_",
        filename,
    )

    file_id = str(uuid.uuid4())

    object_key = (
        f"uploads/{user_id}/{file_id}/"
        f"{quote(safe_filename, safe='')}"
    )

    now = datetime.now(timezone.utc).isoformat()

    file_item = {
        "PK": f"USER#{user_id}",
        "SK": f"FILE#{file_id}",
        "fileId": file_id,
        "filename": safe_filename,
        "contentType": content_type,
        "status": "UPLOADING",
        "objectKey": object_key,
        "createdAt": now,
    }

    # Record the upload before returning the presigned URL.
    table.put_item(Item=file_item)

    upload_url = s3.generate_presigned_url(
        "put_object",
        Params={
            "Bucket": UPLOAD_BUCKET,
            "Key": object_key,
            "ContentType": content_type,
        },
        ExpiresIn=300,
    )

    return {
        "fileId": file_id,
        "filename": safe_filename,
        "uploadUrl": upload_url,
        "objectKey": object_key,
        "expiresIn": 300,
        "maxFileSize": MAX_FILE_SIZE,
    }


def list_files(user_id):
    """List uploaded-file metadata belonging to the user."""

    result = table.query(
        KeyConditionExpression=(
            Key("PK").eq(f"USER#{user_id}")
            & Key("SK").begins_with("FILE#")
        )
    )

    return result.get("Items", [])


# ---------------------------------------------------------
# Main Lambda entry point
# ---------------------------------------------------------

def lambda_handler(event, context):
    """Handle requests from API Gateway HTTP API."""

    method, path = get_method_and_path(event)

    # Handle browser CORS preflight requests.
    if method == "OPTIONS":
        return response(
            200,
            {"message": "OK"},
        )

    try:
        # Authenticate every application request.
        claims = authenticate(event)
        user_id = get_user_id(claims)

        body = get_request_body(event)

        # ---------------------------------------------
        # GET /tasks
        # ---------------------------------------------

        if method == "GET" and path == "/tasks":
            return response(
                200,
                {
                    "tasks": list_tasks(user_id)
                },
            )

        # ---------------------------------------------
        # POST /tasks
        # ---------------------------------------------

        if method == "POST" and path == "/tasks":
            task = create_task(user_id, body)

            return response(
                201,
                task,
            )

        # ---------------------------------------------
        # PATCH /tasks/{taskId}
        # ---------------------------------------------

        if method == "PATCH" and path.startswith("/tasks/"):
            task_id = path.split("/")[-1]

            if not task_id:
                return response(
                    400,
                    {"error": "Task ID is required"},
                )

            task = update_task(
                user_id,
                task_id,
                body,
            )

            return response(
                200,
                task,
            )

        # ---------------------------------------------
        # DELETE /tasks/{taskId}
        # ---------------------------------------------

        if method == "DELETE" and path.startswith("/tasks/"):
            task_id = path.split("/")[-1]

            if not task_id:
                return response(
                    400,
                    {"error": "Task ID is required"},
                )

            result = delete_task(
                user_id,
                task_id,
            )

            return response(
                200,
                result,
            )

        # ---------------------------------------------
        # POST /files/upload-url
        # ---------------------------------------------

        if method == "POST" and path == "/files/upload-url":
            result = create_upload_url(
                user_id,
                body,
            )

            return response(
                200,
                result,
            )

        # ---------------------------------------------
        # GET /files
        # ---------------------------------------------

        if method == "GET" and path == "/files":
            return response(
                200,
                {
                    "files": list_files(user_id)
                },
            )

        # ---------------------------------------------
        # Unknown route
        # ---------------------------------------------

        return response(
            404,
            {"error": "Route not found"},
        )

    # ---------------------------------------------
    # Authentication errors
    # ---------------------------------------------

    except PermissionError as error:
        logger.warning(
            "Authorization rejected: %s",
            error,
        )

        return response(
            403,
            {"error": str(error)},
        )

    except PyJWTError as error:
        logger.warning(
            "JWT validation failed: %s: %s",
            type(error).__name__,
            error,
        )

        return response(
            401,
            {"error": "Invalid or expired access token"},
        )

    # ---------------------------------------------
    # Invalid request errors
    # ---------------------------------------------

    except ValueError as error:
        return response(
            400,
            {"error": str(error)},
        )

    # ---------------------------------------------
    # AWS service errors
    # ---------------------------------------------

    except ClientError as error:
        error_code = (
            error.response.get("Error", {}).get("Code", "")
        )

        if error_code == "ConditionalCheckFailedException":
            return response(
                404,
                {"error": "The requested task was not found"},
            )

        logger.exception(
            "AWS service error: %s",
            error_code,
        )

        return response(
            500,
            {"error": "An AWS service error occurred"},
        )

    # ---------------------------------------------
    # Unexpected errors
    # ---------------------------------------------

    except Exception:
        logger.exception("Unexpected API error")

        return response(
            500,
            {"error": "Internal server error"},
        )
