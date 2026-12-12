
import base64
import json
import logging
import os
import re
import uuid
from datetime import datetime, timezone
from decimal import Decimal
from urllib.parse import quote

import boto3
import jwt
from boto3.dynamodb.conditions import Key
from botocore.exceptions import ClientError
from cryptography.fernet import Fernet, InvalidToken, MultiFernet
from jwt import PyJWKClient
from jwt.exceptions import PyJWTError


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
secrets_manager = boto3.client("secretsmanager")

TASKS_TABLE = os.environ["TASKS_TABLE"]
UPLOAD_BUCKET = os.environ["UPLOAD_BUCKET"]
TASK_ENCRYPTION_SECRET_ARN = os.environ["TASK_ENCRYPTION_SECRET_ARN"]

table = dynamodb.Table(TASKS_TABLE)

# Cache the encryption object across warm Lambda invocations.
_fernet = None


# ---------------------------------------------------------
# Task encryption — AWS Secrets Manager
# ---------------------------------------------------------

def get_fernet():
    """
    Retrieve the Fernet key from AWS Secrets Manager.

    The key is cached for the lifetime of this Lambda execution
    environment. The secret value itself is never logged.
    """

    global _fernet

    if _fernet is not None:
        return _fernet

    result = secrets_manager.get_secret_value(
        SecretId=TASK_ENCRYPTION_SECRET_ARN
    )

    secret_value = result.get("SecretString")

    if not secret_value:
        raise RuntimeError(
            "Task encryption secret does not contain a SecretString"
        )

    try:
        keys = json.loads(secret_value) if secret_value.lstrip().startswith("[") else [secret_value]
        if not isinstance(keys, list) or not keys or not all(isinstance(key, str) for key in keys):
            raise ValueError("Invalid key list")
        _fernet = MultiFernet([Fernet(key.strip().encode("utf-8")) for key in keys])
    except (ValueError, TypeError) as error:
        raise RuntimeError(
            "Task encryption secret contains an invalid key"
        ) from error

    logger.info("Task encryption key loaded successfully")

    return _fernet


def encrypt_task_value(value):
    """Encrypt a task field using the application encryption key."""

    return get_fernet().encrypt(
        value.encode("utf-8")
    ).decode("utf-8")


def decrypt_task_value(value):
    """Decrypt a task field using the application encryption key."""

    try:
        return get_fernet().decrypt(
            value.encode("utf-8")
        ).decode("utf-8")
    except InvalidToken as error:
        logger.error("Task field decryption failed")
        raise RuntimeError(
            "Unable to decrypt stored task data"
        ) from error


def decrypt_task(item):
    """
    Return a task in the original frontend-compatible format.

    Records without encryptionVersion are legacy plaintext records.
    Records with encryptionVersion=1 contain encrypted title/subject.
    """

    task = dict(item)

    encryption_version = task.get("encryptionVersion")

    if encryption_version is None:
        # Preserve compatibility with tasks created before encryption.
        return task

    if encryption_version != 1:
        raise RuntimeError(
            "Unsupported task encryption version"
        )

    task["title"] = decrypt_task_value(task["title"])
    task["subject"] = decrypt_task_value(task["subject"])

    # The frontend does not need to know about storage encryption.
    task.pop("encryptionVersion", None)

    return task


# ---------------------------------------------------------
# Microsoft Entra configuration
# ---------------------------------------------------------

TENANT_ID = os.environ["TENANT_ID"].strip().lower()
API_CLIENT_ID = os.environ["API_CLIENT_ID"].strip()
REQUIRED_SCOPE = os.environ["REQUIRED_SCOPE"].strip()

API_APP_ID_URI = os.environ.get(
    "API_APP_ID_URI",
    f"api://{API_CLIENT_ID}"
).strip()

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

def encode_json(value):
    if isinstance(value, Decimal):
        return int(value) if value == value.to_integral_value() else float(value)
    raise TypeError(f"Unsupported JSON type: {type(value).__name__}")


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
        "body": json.dumps(body, default=encode_json),
    }


# ---------------------------------------------------------
# Microsoft Entra authentication
# ---------------------------------------------------------

def authenticate(event):
    """
    Validate a Microsoft Entra delegated access token.

    Enforces tenant, issuer, audience, RS256 signature,
    expiration, and the required delegated API scope.
    """

    headers = event.get("headers") or {}

    authorization = (
        headers.get("authorization")
        or headers.get("Authorization")
        or ""
    )

    if not authorization.startswith("Bearer "):
        raise jwt.InvalidTokenError("Missing bearer token")

    token = authorization.split(" ", 1)[1].strip()

    if not token:
        raise jwt.InvalidTokenError("Missing bearer token")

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

    if token_tenant != TENANT_ID:
        raise jwt.InvalidTokenError(
            "Token tenant does not match"
        )

    if token_version == "2.0":
        expected_issuer = (
            f"https://login.microsoftonline.com/"
            f"{TENANT_ID}/v2.0"
        )

        jwks_client = JWKS_CLIENTS["2.0"]
        allowed_audiences = [API_CLIENT_ID]

    elif token_version == "1.0":
        expected_issuer = (
            f"https://sts.windows.net/{TENANT_ID}/"
        )

        jwks_client = JWKS_CLIENTS["1.0"]
        allowed_audiences = [
            API_CLIENT_ID,
            API_APP_ID_URI,
        ]

    else:
        raise jwt.InvalidTokenError(
            "Unsupported Microsoft Entra token version"
        )

    logger.info(
        "Validating Entra token: version=%s issuer=%s audience=%s",
        token_version,
        token_issuer,
        token_audience,
    )

    signing_key = jwks_client.get_signing_key_from_jwt(token)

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

    if str(claims.get("tid", "")).lower() != TENANT_ID:
        raise jwt.InvalidTokenError(
            "Token tenant does not match"
        )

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
        raise ValueError(
            "Invalid JSON request body"
        ) from error

    if not isinstance(parsed_body, dict):
        raise ValueError(
            "Request body must be a JSON object"
        )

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

def query_items(user_id, prefix):
    params = {"KeyConditionExpression": Key("PK").eq(f"USER#{user_id}") & Key("SK").begins_with(prefix)}
    while True:
        result = table.query(**params)
        yield from result.get("Items", [])
        if not result.get("LastEvaluatedKey"):
            break
        params["ExclusiveStartKey"] = result["LastEvaluatedKey"]


def public_task(item):
    return {key: item[key] for key in ("taskId", "title", "subject", "done", "createdAt") if key in item}


def list_tasks(user_id):
    """List and decrypt tasks belonging to the authenticated user."""

    return [public_task(decrypt_task(item)) for item in query_items(user_id, "TASK#")]


def create_task(user_id, body):
    """Encrypt and create a new study task."""

    title = str(body.get("title", "")).strip()
    subject = str(body.get("subject", "")).strip()

    if not title:
        raise ValueError("Task title is required")

    if len(title) > 200:
        raise ValueError("Task title is too long")

    if len(subject) > 100:
        raise ValueError("Subject name is too long")

    task_id = str(uuid.uuid4())

    # Keep the API response in plaintext for frontend compatibility.
    item = {
        "PK": f"USER#{user_id}",
        "SK": f"TASK#{task_id}",
        "taskId": task_id,
        "title": title,
        "subject": subject,
        "done": False,
        "createdAt": datetime.now(timezone.utc).isoformat(),
    }

    # Store encrypted task content in DynamoDB.
    stored_item = {
        **item,
        "title": encrypt_task_value(title),
        "subject": encrypt_task_value(subject),
        "encryptionVersion": 1,
    }

    table.put_item(Item=stored_item)

    return public_task(item)


def update_task(user_id, task_id, body):
    """Update task completion status and decrypt the returned task."""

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

    return public_task(decrypt_task(result["Attributes"]))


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
        "expiresAt": int(datetime.now(timezone.utc).timestamp()) + 86400,
        "objectKey": object_key,
        "createdAt": now,
    }

    table.put_item(Item=file_item)

    policy = s3.generate_presigned_post(
        UPLOAD_BUCKET, object_key,
        Fields={"Content-Type": content_type},
        Conditions=[{"Content-Type": content_type}, ["content-length-range", 1, MAX_FILE_SIZE]],
        ExpiresIn=300,
    )
    return {"fileId": file_id, "filename": safe_filename, "uploadUrl": policy["url"],
            "uploadFields": policy["fields"], "expiresIn": 300, "maxFileSize": MAX_FILE_SIZE}


def list_files(user_id):
    """List uploaded-file metadata belonging to the user."""

    fields = ("fileId", "filename", "contentType", "status", "createdAt", "processedAt", "fileSize", "sha256")
    return [{key: item[key] for key in fields if key in item}
            for item in query_items(user_id, "FILE#")]


# ---------------------------------------------------------
# Main Lambda entry point
# ---------------------------------------------------------

def lambda_handler(event, context):
    """Handle requests from API Gateway HTTP API."""

    method, path = get_method_and_path(event)

    if method == "OPTIONS":
        return response(
            200,
            {"message": "OK"},
        )

    try:
        claims = authenticate(event)
        user_id = get_user_id(claims)

        body = get_request_body(event)

        # GET /tasks
        if method == "GET" and path == "/tasks":
            return response(
                200,
                {"tasks": list_tasks(user_id)},
            )

        # POST /tasks
        if method == "POST" and path == "/tasks":
            task = create_task(user_id, body)

            return response(
                201,
                task,
            )

        # PATCH /tasks/{taskId}
        if method == "PATCH" and path.startswith("/tasks/"):
            task_id = (event.get("pathParameters") or {}).get("id")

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

        # DELETE /tasks/{taskId}
        if method == "DELETE" and path.startswith("/tasks/"):
            task_id = (event.get("pathParameters") or {}).get("id")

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

        # POST /files/upload-url
        if method == "POST" and path == "/files/upload-url":
            result = create_upload_url(
                user_id,
                body,
            )

            return response(
                200,
                result,
            )

        # GET /files
        if method == "GET" and path == "/files":
            return response(
                200,
                {"files": list_files(user_id)},
            )

        return response(
            404,
            {"error": "Route not found"},
        )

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
            "JWT validation failed: %s",
            type(error).__name__,
        )

        return response(
            401,
            {"error": "Invalid or expired access token"},
        )

    except ValueError as error:
        return response(
            400,
            {"error": str(error)},
        )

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

    except Exception:
        logger.exception("Unexpected API error")

        return response(
            500,
            {"error": "Internal server error"},
        )
