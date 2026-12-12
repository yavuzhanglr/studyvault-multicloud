# StudyVault — Multicloud Study Planner

StudyVault is a cloud-backed study planner for organizing study tasks and course materials. The React frontend is hosted as an Azure Storage static website, while the application API, database, private file storage, encryption secret, and event-driven file processor run on AWS.

The Azure frontend communicates with the AWS API over HTTPS. Microsoft Entra ID authenticates users, and the API validates delegated access tokens before accessing user-specific data.

## Live application

- **Frontend:** https://studyvaultwebvg77m9.z1.web.core.windows.net
- **AWS API:** `https://avqpu0viph.execute-api.eu-north-1.amazonaws.com`

The deployed frontend is configured to call the AWS API. The API Gateway CORS configuration permits the Azure frontend and the local Vite development origin (`http://localhost:5173`).

## Architecture

```mermaid
flowchart TD
    User[Student in browser]
    Entra[Microsoft Entra ID]
    Azure[Azure Storage static website<br/>React + Vite + MSAL + GA4]
    API[Amazon API Gateway<br/>HTTP API]
    ApiLambda[AWS Lambda<br/>StudyVault API]
    DB[(Amazon DynamoDB<br/>tasks and file metadata)]
    S3[(Private Amazon S3<br/>uploaded materials)]
    Secret[AWS Secrets Manager<br/>Fernet encryption key]
    Processor[AWS Lambda<br/>S3 event file processor]

    User --> Azure
    Azure <-->|Sign-in and delegated access token| Entra
    Azure -->|HTTPS + bearer token| API
    API --> ApiLambda
    ApiLambda --> DB
    ApiLambda --> S3
    ApiLambda --> Secret
    S3 -->|ObjectCreated:Put| Processor
    Processor -->|Read object and calculate SHA-256| S3
    Processor -->|Update processing status and metadata| DB
```

### Main components

| Layer | Service | Responsibility |
|---|---|---|
| Frontend | Azure Storage static website | Hosts the React application and its static assets. |
| Identity | Microsoft Entra ID | Signs users in and issues delegated access tokens for the StudyVault API. |
| API | Amazon API Gateway HTTP API | Exposes the HTTPS application endpoints and forwards requests to Lambda. |
| Application backend | AWS Lambda (`studyvault-api`) | Validates access tokens and handles task, file-metadata, and upload-URL operations. |
| Database | Amazon DynamoDB (`studyvault-data`) | Stores user-partitioned tasks and uploaded-file metadata. |
| Object storage | Private Amazon S3 bucket | Stores uploaded study materials. The browser uploads directly using short-lived pre-signed URLs. |
| Event processing | AWS Lambda (`studyvault-file-processor`) | Runs on S3 `ObjectCreated:Put` events, checks object size, calculates SHA-256, and updates file status. |
| Application secret | AWS Secrets Manager | Stores the Fernet key used to encrypt task titles and subjects. |
| Analytics | Google Analytics 4 | Records page views and selected application events. |

### Request and file-processing flows

1. A user signs in through Microsoft Entra ID. The frontend requests a delegated access token for the StudyVault API.
2. The frontend sends API requests with the token in the `Authorization: Bearer` header.
3. API Gateway forwards requests to the API Lambda. The Lambda verifies the token's signature, tenant, issuer, audience, expiry, and required delegated scope.
4. The API uses the authenticated Entra user identifier to partition that user's records in DynamoDB.
5. For an upload, the API creates file metadata and returns a pre-signed S3 `PUT` URL. The browser uploads the file directly to the private bucket.
6. S3 emits an `ObjectCreated:Put` event. The file-processor Lambda reads the object, checks its size, computes a SHA-256 digest, and updates the DynamoDB file record to `PROCESSED` or `FAILED`.

## Features

- Microsoft Entra ID sign-in and sign-out.
- User-specific task creation, completion, deletion, and persistence.
- Study-material uploads for PDF, TXT, DOCX, and PPTX files.
- Private S3 storage with short-lived pre-signed upload URLs.
- Event-driven file-integrity processing and SHA-256 metadata.
- Application-level encryption of task titles and subjects using Fernet, with the key stored in AWS Secrets Manager.
- Google Analytics 4 page-view tracking and custom events (`task_created` and `material_uploaded`).
- Multicloud infrastructure provisioned with Terraform.
- GitHub Actions CI, Terraform plans on pull requests, and OIDC-based deployment from `main`.

## Repository layout

```text
.
├── .github/
│   └── workflows/
│       ├── ci.yml                 # Pull-request checks and Terraform plans
│       └── deploy.yml             # Deployment workflow for main
├── backend/
│   ├── api/
│   │   ├── handler.py             # API Lambda handler
│   │   └── requirements.txt        # API Lambda Python dependencies
│   ├── processor/
│   │   └── handler.py             # S3 event processor Lambda handler
│   └── dist/                      # Generated Lambda ZIPs (not source files)
├── docs/                          # Project documentation and supporting material
├── frontend/
│   ├── src/                        # React application source
│   ├── redirect.html               # Entra authentication redirect page
│   ├── package.json
│   └── .env.local                  # Local-only frontend configuration (not committed)
├── infra/
│   ├── bootstrap/                  # S3 Terraform state bucket
│   ├── aws/                        # API, Lambda, DynamoDB, S3, IAM and Secrets Manager
│   └── azure/                      # Resource group, static website and GitHub OIDC identity
└── README.md
```

## Technology stack

- **Frontend:** React 19, Vite 8, Microsoft Authentication Library (MSAL), `react-ga4`.
- **AWS backend:** Python 3.12, AWS Lambda, API Gateway HTTP API, DynamoDB, S3, Secrets Manager.
- **Azure hosting:** Azure Storage static website.
- **Identity:** Microsoft Entra ID; JWT validation with PyJWT and Microsoft signing keys.
- **Encryption and integrity:** Fernet via `cryptography`; SHA-256 file digest.
- **Infrastructure as code:** Terraform (version `1.11.0` or later).
- **CI/CD:** GitHub Actions with AWS and Azure OpenID Connect federation.

## Local frontend development

### Prerequisites

- Node.js 22 or a compatible version supported by the project.
- npm.
- A configured Microsoft Entra app registration for the frontend and an exposed delegated API scope.
- Access to the deployed StudyVault API, or an independently deployed backend.

### 1. Install dependencies

```powershell
cd frontend
npm ci
```

### 2. Configure frontend environment variables

Create `frontend/.env.local` (do not commit it) with the following Vite variables:

```dotenv
VITE_API_BASE_URL=https://avqpu0viph.execute-api.eu-north-1.amazonaws.com
VITE_ENTRA_TENANT_ID=<MICROSOFT_ENTRA_TENANT_ID>
VITE_ENTRA_FRONTEND_CLIENT_ID=<FRONTEND_APP_CLIENT_ID>
VITE_ENTRA_API_SCOPE=api://<API_APP_CLIENT_ID>/access_as_user
VITE_GA_MEASUREMENT_ID=<GA4_MEASUREMENT_ID>
```

Use the values from the Entra app registrations and the GA4 property configured for your environment. The frontend redirect URI is derived from the current origin and ends in `/redirect.html`. Register the corresponding local and production redirect URIs in the Entra frontend app registration. For local development, the URI is:

```text
http://localhost:5173/redirect.html
```

The `VITE_*` values are compiled into the browser bundle. They must not contain client secrets, passwords, private keys, or other confidential values.

### 3. Start the development server

```powershell
npm run dev
```

Open the Vite URL, normally `http://localhost:5173`, and sign in with an authorized Entra account.

### 4. Build and lint

From the `frontend` directory:

```powershell
npm run lint
npm run build
```

Or from the repository root:

```powershell
npm run lint --prefix frontend
npm run build --prefix frontend
```

## Backend configuration

The API Lambda uses the dependencies in `backend/api/requirements.txt`:

- `PyJWT[crypto]`
- `cryptography`

AWS SDK access is provided by the Lambda Python runtime through `boto3`.

The API Lambda is configured through environment variables managed by Terraform, including:

- `TASKS_TABLE`
- `UPLOAD_BUCKET`
- `TENANT_ID`
- `API_CLIENT_ID`
- `REQUIRED_SCOPE`
- `ALLOWED_ORIGIN`
- `TASK_ENCRYPTION_SECRET_ARN`

The file-processor Lambda uses `TASKS_TABLE` and receives S3 object-created event notifications.

### Task encryption

The API Lambda retrieves the Fernet key from AWS Secrets Manager using its execution role. The key is cached in the warm Lambda execution environment and is never returned to the frontend or written to application logs. New task titles and subjects are encrypted before being stored in DynamoDB and decrypted by the API when returning task data. The handler also supports older records that predate application-level encryption.

### File processing behavior

The upload interface accepts PDF, TXT, DOCX, and PPTX files and enforces a 20 MB limit in the browser. The event processor independently checks the uploaded object's size, calculates its SHA-256 digest, and updates its status. This implementation performs integrity/metadata processing; it does not extract document text, generate summaries, or perform antivirus scanning.

## Terraform and remote state

Terraform configurations are separated by responsibility:

- `infra/bootstrap`: creates the S3 bucket used for Terraform state, with versioning, server-side encryption, and public-access blocking.
- `infra/aws`: provisions the AWS API, Lambda functions, DynamoDB table, private uploads bucket, IAM roles and policies, Secrets Manager secret, and GitHub Actions OIDC roles.
- `infra/azure`: provisions the Azure resource group, static website hosting, GitHub Actions managed identities, federated credentials, and role assignments.

The project's three Terraform configurations use the same S3 remote-state bucket with separate keys:

| Configuration | Remote state key |
|---|---|
| Bootstrap | `studyvault/bootstrap/terraform.tfstate` |
| AWS | `studyvault/aws/terraform.tfstate` |
| Azure | `studyvault/azure/terraform.tfstate` |

The backend uses S3 encryption and native state locking (`use_lockfile = true`). The bootstrap state was migrated from local state to the remote backend after the state bucket had been created.

> **Existing project environment:** the committed backend configuration refers to the state bucket provisioned for this StudyVault deployment. A separate fork or independent deployment must create its own state bucket and update the backend configuration before initializing Terraform. Do not point two independent deployments at the same state keys.

### Inspect infrastructure plans

Configure AWS CLI credentials for the project's AWS account and region, and Azure authentication as required by the AzureRM provider. Then run from the repository root:

```powershell
terraform -chdir=infra/bootstrap init
terraform -chdir=infra/bootstrap plan

terraform -chdir=infra/aws init
terraform -chdir=infra/aws plan

terraform -chdir=infra/azure init
terraform -chdir=infra/azure plan
```

The AWS Terraform configuration calculates Lambda `source_code_hash` from the ZIP files in `backend/dist`. GitHub Actions builds these deployment archives in its Linux runner using a deterministic packaging step. Locally generated ZIPs can have different hashes; inspect an AWS plan before applying it, and use the deployment workflow for normal Lambda releases.

## External configuration and resources

The cloud infrastructure listed in the Terraform sections is managed as code. A small number of integrations require configuration in their respective service consoles or GitHub repository settings and are consumed by the application/workflows as configuration:

- **Microsoft Entra ID app registrations:** configure the frontend single-page application, the backend API application, the exposed delegated `access_as_user` scope, and the required local/production redirect URIs. The API application/client identifiers and tenant identifier are supplied to Terraform and the frontend build.
- **Google Analytics 4 property:** create or select the GA4 property and provide its measurement ID as `VITE_GA_MEASUREMENT_ID`.
- **GitHub repository settings:** configure the repository variables consumed by the workflows. The AWS IAM OIDC roles, Azure managed identities, federated credentials, and their cloud role assignments are managed by Terraform; GitHub repository-side variables/settings remain repository configuration.

These are integration/configuration dependencies rather than additional application compute or storage resources. Record any other manually created cloud resources here, with the reason they are outside Terraform, if the deployment environment contains any.

## CI/CD and GitHub Actions

Two workflows automate validation and deployment:

### `ci.yml` — pull requests

The workflow runs checks for changes targeting `main`, including:

- Frontend dependency installation, linting, and production build.
- Installation of backend API dependencies and Python compilation checks for both Lambda handlers.
- Terraform formatting checks.
- AWS and Azure Terraform plans using dedicated pull-request identities and OIDC federation (where the workflow's trust conditions permit it).

### `deploy.yml` — main branch deployment

A push to `main` or a manual workflow dispatch triggers deployment. The workflow:

1. Builds the React frontend using repository-provided Vite configuration variables.
2. Packages both Python 3.12 Lambda functions in the GitHub Actions runner.
3. Authenticates to AWS and Azure using GitHub OIDC federation rather than long-lived cloud credentials.
4. Applies the Terraform configurations.
5. Publishes the frontend build to the Azure Storage static website.

The repository's Actions variables and cloud-side federated credentials must be configured for the workflow. Do not place AWS access keys, Azure client secrets, Entra client secrets, or application encryption keys in the repository.

## Analytics

Google Analytics 4 is initialized by the frontend using `VITE_GA_MEASUREMENT_ID`. The application sends page-view events when users move between Dashboard, My Tasks, and Study Materials. It also records the custom events:

- `task_created` — after the API successfully creates a task.
- `material_uploaded` — after the file upload succeeds.

Analytics errors are caught so they do not interrupt normal application operations.

## Security notes

- The API requires a Microsoft Entra bearer token and validates its cryptographic signature, issuer, audience, expiry, tenant, and required delegated scope.
- DynamoDB partition keys are based on the authenticated Entra user identifier so API operations are scoped to the signed-in user.
- The uploads bucket is private and its public-access block is managed by Terraform.
- The browser receives short-lived pre-signed S3 upload URLs; it does not receive AWS credentials.
- Task titles and subjects are encrypted at the application layer. The Fernet key is held in AWS Secrets Manager and accessed by the API Lambda execution role.
- Terraform state is stored remotely with encryption, versioning, and locking. State files and backups must not be committed to Git.
- Frontend `VITE_*` settings are public build-time configuration, not a place for secrets.

## Operational notes

- AWS region: `eu-north-1`.
- Azure region: `swedencentral`.
- Local Vite origin permitted by API Gateway: `http://localhost:5173`.
- Production frontend origin is configured in the AWS Terraform variables and API Gateway CORS settings.
- Uploaded files are stored in S3; DynamoDB stores the associated user-scoped metadata and processing status.
- The file processor computes a SHA-256 digest for integrity metadata. This is not a document-content extraction or malware-scanning pipeline.

## Troubleshooting

**The browser reports a CORS error on localhost**

Confirm that Vite is running at `http://localhost:5173` and that this exact origin is included in the API Gateway HTTP API CORS configuration. If Vite selects a different port, update the allowed origin accordingly and apply the API Gateway Terraform change.

**Microsoft sign-in succeeds but API calls return 401 or 403**

Check the requested delegated scope, tenant ID, API application client ID, and Entra app registration configuration. A 401 indicates an invalid or expired token; a 403 can indicate a missing bearer token, tenant mismatch, or missing required scope.

**Terraform proposes Lambda package updates unexpectedly**

Compare the locally generated ZIP packages with the currently deployed Lambda package hashes. The GitHub Actions workflow uses a controlled Linux packaging process; do not apply an unexpected Lambda update solely to clear a local plan difference.

**An uploaded file remains in a processing state**

Check the S3 object-created notification, the file-processor Lambda's CloudWatch logs, its DynamoDB permissions, and the file's metadata record. The expected terminal status is `PROCESSED` or `FAILED`.

## Project scope

StudyVault currently provides study-task management and private study-material storage with event-driven file-integrity processing. It does not currently provide document text extraction, OCR, AI-generated summaries, or antivirus scanning.
