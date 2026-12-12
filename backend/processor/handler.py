
import hashlib
import os
from datetime import datetime, timezone
from urllib.parse import unquote_plus

import boto3
from botocore.exceptions import ClientError

s3 = boto3.client("s3")
dynamodb = boto3.resource("dynamodb")

TABLE_NAME = os.environ["TASKS_TABLE"]
table = dynamodb.Table(TABLE_NAME)

MAX_FILE_SIZE = 20 * 1024 * 1024  # 20 MB


def update_file_status(user_id, file_id, status, **attributes):
    expression_names = {"#status": "status"}
    expression_values = {":status": status}
    updates = ["#status = :status"]

    for name, value in attributes.items():
        expression_names[f"#{name}"] = name
        expression_values[f":{name}"] = value
        updates.append(f"#{name} = :{name}")

    table.update_item(
        Key={
            "PK": f"USER#{user_id}",
            "SK": f"FILE#{file_id}",
        },
        UpdateExpression="SET " + ", ".join(updates) + " REMOVE expiresAt",
        ExpressionAttributeNames=expression_names,
        ExpressionAttributeValues=expression_values,
        ConditionExpression="attribute_exists(PK) AND attribute_exists(SK)",
    )


def lambda_handler(event, context):
    processed = []

    for record in event.get("Records", []):
        bucket = record["s3"]["bucket"]["name"]
        key = unquote_plus(record["s3"]["object"]["key"])

        # Expected: uploads/{user_id}/{file_id}/{filename}
        parts = key.split("/")

        if len(parts) < 4 or parts[0] != "uploads":
            print(f"Skipping unexpected object key: {key}")
            continue

        user_id = parts[1]
        file_id = parts[2]

        try:
            metadata = s3.head_object(Bucket=bucket, Key=key)
            file_size = metadata["ContentLength"]

            if file_size > MAX_FILE_SIZE:
                raise ValueError("File exceeds the 20 MB limit")

            if file_size == 0:
                raise ValueError("Empty files are not supported")

            result = s3.get_object(Bucket=bucket, Key=key)
            digest = hashlib.sha256()

            try:
                for chunk in iter(
                    lambda: result["Body"].read(1024 * 1024), b""
                ):
                    digest.update(chunk)
            finally:
                result["Body"].close()

            sha256 = digest.hexdigest()

            update_file_status(
                user_id,
                file_id,
                "PROCESSED",
                sha256=sha256,
                processedAt=datetime.now(timezone.utc).isoformat(),
                fileSize=file_size,
            )

            processed.append({
                "fileId": file_id,
                "status": "PROCESSED",
                "sha256": sha256,
            })

            print(f"Successfully processed file: {file_id}")

        except Exception as exc:
            print(
                f"Processing failed for file {file_id}: "
                f"{type(exc).__name__}: {str(exc)[:200]}"
            )

            try:
                update_file_status(
                    user_id,
                    file_id,
                    "FAILED",
                    error=str(exc)[:200],
                )
            except ClientError as update_error:
                print(
                    "Could not update failed status: "
                    f"{update_error.response['Error']['Code']}"
                )

    return {
        "processed": processed,
        "count": len(processed),
    }
