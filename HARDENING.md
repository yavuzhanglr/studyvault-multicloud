# Hardening update — deployment notes

Based on the supplied main archive (853914c12849de45fd428a5bbf20d6d8a3a2d5a1). Copy changed files into a new branch of your existing repository, not over `.git`, `.env.local`, Terraform state, or installed dependencies. No cloud resources were modified during preparation.

## Deployment prerequisites

The existing deployment role cannot edit its own IAM policy. The new TTL permission is scoped to the existing DynamoDB table. Before merging, use your AWS administrator credentials and the AWS Console IAM role `studyvault-github-actions-role` to add `dynamodb:UpdateTimeToLive` to the existing ManageStudyVaultDatabase statement of its inline policy (same table ARN). This matches the Terraform change; do not grant broad IAM write access. Verify the deployment workflow uses the existing Azure frontend origin variable. Run `terraform fmt -recursive infra` locally and inspect PR plans. Reject unexpected replacements or deletions. The new API returns POST policies only; old cached frontends cannot upload until refreshed. Coordinate the backend and frontend deployment in one release; do not deploy just one side. Existing presigned PUT URLs may remain usable until expiration.

## Checks

Run `python -m pip install -r backend/api/requirements.txt boto3`, then `python -m unittest discover -s backend/tests -v`. Run `npm ci`, `npm run lint`, `npm run build` in frontend. Open a PR and inspect all checks and plans before merging. After deployment, hard refresh the frontend, test sign-in/out, task CRUD, upload a small PDF and confirm PROCESSED, verify a >20 MiB POST is rejected by S3, verify localhost upload and GA4 events. Test with two accounts to verify isolation. Verify existing encrypted tasks still decrypt. Never change the existing key just to deploy this update.

## Remaining work

Azure RBAC administrator remains unrestricted; remove or constrain it in a separately reviewed administrator-led change, not in this release. CloudWatch retention/access logs, file download/delete, upload progress, full frontend/backend modularization, unused dependency cleanup and packaging refactor are deferred. Existing oversized objects and stale UPLOADING records are not removed. TTL only removes metadata, not S3 objects; it is asynchronous. Presigned POST policies can be reused until expiry; MIME type is client-declared, not malware scanning. MultiFernet supports multiple keys but no automatic migration/rotation job is provided. Pagination collects all records, so very large responses may need cursor-based API pagination. Tests mock AWS and do not prove live cloud behavior. Terraform CLI and frontend dependencies were unavailable in the preparation environment; run the checks above before deploying.
