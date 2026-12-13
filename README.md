# StudyVault — Multicloud Study Planner

StudyVault is a cloud-backed study planner for organizing study tasks and course materials. The **React frontend is hosted on Azure** (Storage static website), while the **API, database, private file storage, encryption secret, and event-driven file processor run on AWS**. **Microsoft Entra ID** authenticates users, and the AWS API validates delegated access tokens before touching any user data.

Cloud infrastructure across AWS and Azure is provisioned with Terraform and deployed through GitHub Actions using OpenID Connect (OIDC). Microsoft Entra app registrations, GA4 property configuration, and GitHub repository variables are maintained as external integration settings. No long-lived cloud credentials are stored in the repository.

## Live application

| Component | URL |
| --------- | --- |
| Frontend (Azure) | https://studyvaultwebvg77m9.z1.web.core.windows.net |
| API (AWS) | `https://avqpu0viph.execute-api.eu-north-1.amazonaws.com` |

API Gateway CORS permits the Azure frontend origin and the local Vite origin (`http://localhost:5173`).

## Demo video
[Watch the StudyVault project demonstration on YouTube](https://www.youtube.com/watch?v=emRPUegMaCQ).

## Cost

<img width="722" height="450" alt="image" src="https://github.com/user-attachments/assets/08ec09bf-c0cb-4307-bc48-756941304e97" />

<img width="2227" height="666" alt="image" src="https://github.com/user-attachments/assets/a2aa8049-78f6-4e36-8a93-712a0cc45aee" />



## Table of contents

- [Architecture](#architecture)
- [Azure, AWS, and Microsoft Entra integration](#azure-aws-and-microsoft-entra-integration)
- [Features](#features)
- [Data flows](#data-flows)
- [Repository layout](#repository-layout)
- [Technology stack](#technology-stack)
- [Local development and environment configuration](#local-development-and-environment-configuration)
- [Backend configuration](#backend-configuration)
- [Task encryption](#task-encryption)
- [File-processing security](#file-processing-security)
- [Terraform and remote state](#terraform-and-remote-state)
- [CI/CD with GitHub Actions and OIDC](#cicd-with-github-actions-and-oidc)
- [Analytics (GA4)](#analytics-ga4)
- [Security notes](#security-notes)
- [Operational notes](#operational-notes)
- [Troubleshooting](#troubleshooting)
- [External configuration dependencies](#external-configuration-dependencies)
- [Project scope](#project-scope)

---

## Architecture

```mermaid
flowchart TD
    User["Student<br/>(browser)"]

    subgraph MS["Microsoft"]
        Entra["Microsoft Entra ID<br/>sign-in + delegated access tokens"]
    end

    subgraph AZ["Azure (swedencentral)"]
        Web["Azure Storage static website<br/>React + Vite + MSAL + GA4"]
    end

    subgraph AWS["AWS (eu-north-1)"]
        APIGW["Amazon API Gateway<br/>HTTP API"]
        ApiLambda["Lambda: studyvault-api<br/>JWT validation, tasks, upload URLs"]
        DB[("DynamoDB: studyvault-data<br/>tasks + file metadata")]
        S3[("Private S3 bucket<br/>uploaded materials")]
        Secret["Secrets Manager<br/>Fernet encryption key"]
        Processor["Lambda: studyvault-file-processor<br/>size check + SHA-256"]
    end

    subgraph GH["GitHub"]
        Actions["GitHub Actions<br/>CI + deploy via OIDC"]
    end

    GA4["Google Analytics 4"]

    User --> Web
    Web <-->|"sign-in / access token"| Entra
    Web -->|"HTTPS + Bearer token"| APIGW
    Web -.->|"page views + events"| GA4
    APIGW --> ApiLambda
    ApiLambda --> DB
    ApiLambda --> S3
    ApiLambda --> Secret
    Web -->|"pre-signed POST"| S3
    S3 -->|"ObjectCreated:*"| Processor
    Processor -->|"read object"| S3
    Processor -->|"status + SHA-256"| DB

    Actions -.->|"OIDC: Terraform apply"| AWS
    Actions -.->|"OIDC: Terraform apply + site publish"| AZ
```

### Main components

| Layer | Service | Responsibility |
| ----- | ------- | -------------- |
| Frontend | Azure Storage static website | Hosts the React application and static assets. |
| Identity | Microsoft Entra ID | Signs users in and issues delegated access tokens for the StudyVault API. |
| API | Amazon API Gateway (HTTP API) | Exposes HTTPS endpoints and forwards requests to Lambda. |
| Application backend | AWS Lambda (`studyvault-api`) | Validates access tokens; handles task, file-metadata, and upload-URL operations. |
| Database | Amazon DynamoDB (`studyvault-data`) | Stores user-partitioned tasks and uploaded-file metadata. |
| Object storage | Private Amazon S3 bucket | Stores uploaded study materials; the browser uploads directly via short-lived pre-signed URLs. |
| Event processing | AWS Lambda (`studyvault-file-processor`) | Triggered by S3 `ObjectCreated:*`; checks size, computes SHA-256, updates file status. |
| Application secret | AWS Secrets Manager | Stores the Fernet key used to encrypt task titles and subjects. |
| Analytics | Google Analytics 4 | Records page views and selected application events. |

---

## Azure, AWS, and Microsoft Entra integration

**Why multicloud?** Each cloud is used for what it does in this project: Azure serves the static frontend and hosts GitHub-facing deployment identities, AWS runs the serverless backend and data plane, and Entra provides a single identity layer that both sides trust.

### Microsoft Entra ID

- Two app registrations are used: a **single-page application** registration for the frontend, and a **backend API** registration that exposes the delegated scope `access_as_user`.
- The frontend uses MSAL to sign users in and requests an access token for `api://<API_APP_CLIENT_ID>/access_as_user`.
- The AWS API Lambda validates every token: **signature** (Microsoft signing keys via PyJWT), **tenant**, **issuer**, **audience**, **expiry**, and the **required delegated scope**.
- The authenticated Entra user identifier becomes the DynamoDB partition key, so each user's data is isolated.

### Azure

- Terraform (`infra/azure`) provisions the resource group, the Storage static website, GitHub Actions managed identities, federated credentials, and role assignments.
- Region: `swedencentral`.
- The frontend build is published to the static website container by the deploy workflow.

### AWS

- Terraform (`infra/aws`) provisions API Gateway, both Lambda functions, the DynamoDB table, the private uploads bucket, IAM roles and policies, the Secrets Manager secret, and the GitHub Actions OIDC roles.
- Region: `eu-north-1`.
- The Terraform state bucket is created by `infra/bootstrap` and is shared (with separate keys) by all three configurations.

### Cross-cloud trust

| From | To | Mechanism |
| ---- | -- | --------- |
| Browser (Azure-hosted app) | Entra ID | MSAL sign-in, delegated access token |
| Browser | AWS API Gateway | HTTPS + `Authorization: Bearer` token, CORS-restricted origins |
| AWS API Lambda | Entra signing keys | JWT signature validation |
| GitHub Actions | AWS | OIDC → IAM role assumption |
| GitHub Actions | Azure | OIDC → federated credential on a managed identity |

---

## Features

- Microsoft Entra ID sign-in and sign-out.
- User-specific task creation, completion, deletion, and persistence.
- Study-material uploads for **PDF, TXT, DOCX, and PPTX** files (20 MiB browser and S3 policy limit).
- Private S3 storage with short-lived pre-signed upload URLs.
- Event-driven file-integrity processing with SHA-256 metadata and a `PROCESSED` / `FAILED` status.
- Application-level encryption of task titles and subjects (Fernet; key in AWS Secrets Manager).
- Google Analytics 4 page views and custom events (`task_created`, `material_uploaded`).
- Multicloud infrastructure as code with Terraform.
- GitHub Actions CI, Terraform plans on pull requests, and OIDC-based deployment from `main`.

---

## Data flows

### Authentication and API requests

```mermaid
sequenceDiagram
    autonumber
    actor U as Student
    participant FE as Frontend (Azure)
    participant E as Microsoft Entra ID
    participant GW as API Gateway
    participant L as API Lambda
    participant D as DynamoDB

    U->>FE: Open app
    FE->>E: Sign in (MSAL)
    E-->>FE: Delegated access token (access_as_user)
    FE->>GW: Request + Bearer token
    GW->>L: Forward request
    L->>L: Validate signature, tenant, issuer,<br/>audience, expiry, scope
    L->>D: Query/write by Entra user ID
    D-->>L: Records
    L-->>FE: JSON response
```

### Task creation (with encryption)

1. The frontend sends the task to the API with the bearer token.
2. The API Lambda validates the token, loads the Fernet key from Secrets Manager (cached while warm), and **encrypts the title and subject**.
3. The encrypted task is stored in DynamoDB under the user's partition key.
4. On read, the API decrypts the fields before returning them. Legacy unencrypted records are still supported.
5. The frontend emits a GA4 `task_created` event after a successful response.

### File upload and processing

```mermaid
sequenceDiagram
    autonumber
    participant FE as Frontend
    participant L as API Lambda
    participant D as DynamoDB
    participant S as Private S3 bucket
    participant P as File-processor Lambda

    FE->>L: Request upload (file name, type) + Bearer token
    L->>D: Create file metadata record
    L-->>FE: Short-lived pre-signed POST policy
    FE->>S: POST file directly (no AWS credentials)
    S-->>P: ObjectCreated:* event
    P->>S: Read object
    P->>P: Check size, compute SHA-256
    P->>D: Update record → PROCESSED or FAILED (+ SHA-256)
    FE->>FE: Emit GA4 material_uploaded event
```

---

## Repository layout

```
.
├── .github/
│   └── workflows/
│       ├── ci.yml                 # Pull-request checks and Terraform plans
│       └── deploy.yml             # Deployment workflow for main
├── backend/
│   ├── api/
│   │   ├── handler.py             # API Lambda handler
│   │   └── requirements.txt       # API Lambda Python dependencies
│   ├── processor/
│   │   └── handler.py             # S3 event processor Lambda handler
│   └── dist/                      # Generated Lambda ZIPs (build output, not source)
├── docs/                          # Project documentation and supporting material
├── frontend/
│   ├── src/                       # React application source
│   ├── redirect.html              # Entra authentication redirect page
│   ├── package.json
│   └── .env.local                 # Local-only frontend configuration (not committed)
├── infra/
│   ├── bootstrap/                 # S3 Terraform state bucket
│   ├── aws/                       # API, Lambda, DynamoDB, S3, IAM, Secrets Manager, GitHub OIDC roles
│   └── azure/                     # Resource group, static website, GitHub OIDC identities
└── README.md
```

---

## Technology stack

| Area | Technology |
| ---- | ---------- |
| Frontend | React 19, Vite 8, Microsoft Authentication Library (MSAL), `react-ga4` |
| AWS backend | Python 3.12, Lambda, API Gateway HTTP API, DynamoDB, S3, Secrets Manager |
| Azure hosting | Azure Storage static website |
| Identity | Microsoft Entra ID; JWT validation with PyJWT and Microsoft signing keys |
| Encryption and integrity | Fernet (`cryptography`), SHA-256 file digest |
| Infrastructure as code | Terraform `>= 1.11.0` |
| CI/CD | GitHub Actions with AWS and Azure OIDC federation |

---

## Local development and environment configuration

### Prerequisites

- Node.js 22 (or a compatible supported version) and npm.
- A Microsoft Entra **frontend app registration** and a **backend API registration** exposing the delegated scope `access_as_user`.
- Access to the deployed StudyVault API, or an independently deployed backend.

### 1. Install dependencies

```bash
cd frontend
npm ci
```

### 2. Configure environment variables

Create `frontend/.env.local` (**never commit it**):

```bash
VITE_API_BASE_URL=https://avqpu0viph.execute-api.eu-north-1.amazonaws.com
VITE_ENTRA_TENANT_ID=<MICROSOFT_ENTRA_TENANT_ID>
VITE_ENTRA_FRONTEND_CLIENT_ID=<FRONTEND_APP_CLIENT_ID>
VITE_ENTRA_API_SCOPE=api://<API_APP_CLIENT_ID>/access_as_user
VITE_GA_MEASUREMENT_ID=<GA4_MEASUREMENT_ID>
```

| Variable | Purpose |
| -------- | ------- |
| `VITE_API_BASE_URL` | Base URL of the AWS HTTP API. |
| `VITE_ENTRA_TENANT_ID` | Entra tenant used for sign-in. |
| `VITE_ENTRA_FRONTEND_CLIENT_ID` | Client ID of the frontend SPA registration. |
| `VITE_ENTRA_API_SCOPE` | Delegated scope requested for API access. |
| `VITE_GA_MEASUREMENT_ID` | GA4 measurement ID (`G-XXXXXXXXXX`). |

The frontend redirect URI is derived from the current origin and ends in `/redirect.html`. Register both the local and production URIs in the Entra frontend app registration. For local development:

```
http://localhost:5173/redirect.html
```

> **Important:** `VITE_*` values are compiled into the public browser bundle. Never put client secrets, passwords, private keys, or other confidential values in them.

### 3. Run the dev server

```bash
npm run dev
```

Open `http://localhost:5173` and sign in with an authorized Entra account.

### 4. Lint and build

```bash
# from frontend/
npm run lint
npm run build

# or from the repository root
npm run lint --prefix frontend
npm run build --prefix frontend
```

---

## Backend configuration

The API Lambda depends on (`backend/api/requirements.txt`):

- `PyJWT[crypto]`
- `cryptography`

`boto3` is provided by the Lambda Python runtime.

Environment variables for the API Lambda (managed by Terraform):

| Variable | Purpose |
| -------- | ------- |
| `TASKS_TABLE` | DynamoDB table name. |
| `UPLOAD_BUCKET` | Private S3 bucket for uploads. |
| `TENANT_ID` | Expected Entra tenant. |
| `API_CLIENT_ID` | Expected token audience (API app registration). |
| `REQUIRED_SCOPE` | Required delegated scope (`access_as_user`). |
| `ALLOWED_ORIGIN` | Allowed frontend origin. |
| `TASK_ENCRYPTION_SECRET_ARN` | ARN of the Secrets Manager secret holding the Fernet key. |

The file-processor Lambda uses `TASKS_TABLE` and receives S3 object-created notifications.

---

## Task encryption

- Task **titles and subjects** are encrypted at the application layer using **Fernet** (authenticated symmetric encryption) before being written to DynamoDB.
- The Fernet key lives in **AWS Secrets Manager**. The API Lambda reads it through its **execution role** and caches it in the warm execution environment.
- The key is **never returned to the frontend** and **never written to application logs**.
- The API decrypts fields when returning task data, and still handles older records created before encryption was introduced.
- This is in addition to DynamoDB's own encryption at rest; it protects field contents from anyone with raw table access but without access to the secret.

---

## File-processing security

| Control | Detail |
| ------- | ------ |
| Private bucket | Uploads bucket is private; the public-access block is managed by Terraform. |
| No AWS credentials in the browser | The browser only receives a short-lived pre-signed POST policy. |
| Authenticated issuance | Upload URLs are issued only after Entra token validation; metadata is partitioned by user ID. |
| Allowed types | The UI accepts PDF, TXT, DOCX, and PPTX files. |
| Size limit | 20 MB enforced in the browser; the processor **independently re-checks** object size. |
| Integrity | The processor computes a **SHA-256** digest and records it in the file's metadata. |
| Status tracking | Records end in `PROCESSED` or `FAILED`. |

**What this is not:** the pipeline performs integrity and metadata processing only. It does **not** extract document text, run OCR, generate summaries, or perform antivirus/malware scanning.

---

## Terraform and remote state

Terraform is split by responsibility:

| Directory | Manages |
| --------- | ------- |
| `infra/bootstrap` | The S3 bucket that stores Terraform state (versioning, server-side encryption, public-access block). |
| `infra/aws` | API Gateway, Lambdas, DynamoDB, uploads bucket, IAM, Secrets Manager, GitHub OIDC roles. |
| `infra/azure` | Resource group, static website, GitHub managed identities, federated credentials, role assignments. |

All three configurations use the **same S3 state bucket with separate keys**, S3 encryption, and native state locking (`use_lockfile = true`):

| Configuration | Remote state key |
| ------------- | ---------------- |
| Bootstrap | `studyvault/bootstrap/terraform.tfstate` |
| AWS | `studyvault/aws/terraform.tfstate` |
| Azure | `studyvault/azure/terraform.tfstate` |

> The bootstrap state was originally local and was **migrated to the remote backend** after the state bucket was created.

### 1. Bootstrap

```hcl
# infra/bootstrap
terraform {
  backend "s3" {
    bucket       = "<STATE_BUCKET_NAME>"
    key          = "studyvault/bootstrap/terraform.tfstate"
    region       = "<STATE_BUCKET_REGION>"
    encrypt      = true
    use_lockfile = true
  }
}
```

### 2. AWS

```hcl
# infra/aws
terraform {
  backend "s3" {
    bucket       = "<STATE_BUCKET_NAME>"
    key          = "studyvault/aws/terraform.tfstate"
    region       = "<STATE_BUCKET_REGION>"
    encrypt      = true
    use_lockfile = true
  }
}
```

### 3. Azure

```hcl
# infra/azure
terraform {
  backend "s3" {
    bucket       = "<STATE_BUCKET_NAME>"
    key          = "studyvault/azure/terraform.tfstate"
    region       = "<STATE_BUCKET_REGION>"
    encrypt      = true
    use_lockfile = true
  }
}
```

> Replace the placeholders with the values in your committed backend configuration. The committed config points at the state bucket provisioned for this deployment. **A fork or independent deployment must create its own state bucket and update the backend blocks first.** Never point two independent deployments at the same state keys, and never commit state files or backups.

### Inspecting plans

Configure AWS CLI credentials for the project's account/region and Azure authentication for the AzureRM provider, then from the repository root:

```bash
terraform -chdir=infra/bootstrap init
terraform -chdir=infra/bootstrap plan

terraform -chdir=infra/aws init
terraform -chdir=infra/aws plan

terraform -chdir=infra/azure init
terraform -chdir=infra/azure plan
```

The AWS configuration computes each Lambda's `source_code_hash` from the ZIPs in `backend/dist`. GitHub Actions builds those archives on a Linux runner with a deterministic packaging step; locally built ZIPs can hash differently. **Review any AWS plan that shows Lambda updates before applying**, and use the deployment workflow for normal Lambda releases.

---

## CI/CD with GitHub Actions and OIDC

```mermaid
flowchart LR
    PR["Pull request to main"] --> CI["ci.yml"]
    CI --> C1["Frontend: npm ci, lint, build"]
    CI --> C2["Backend: install deps,<br/>compile both handlers"]
    CI --> C3["terraform fmt check"]
    CI --> C4["AWS + Azure terraform plan<br/>(PR identities via OIDC)"]

    Push["Push to main / manual dispatch"] --> Deploy["deploy.yml"]
    Deploy --> D1["Build frontend (Vite)"]
    Deploy --> D2["Package both Python 3.12 Lambdas"]
    Deploy --> D3["OIDC login to AWS + Azure"]
    D3 --> D4["terraform apply"]
    D4 --> D5["Publish frontend to Azure static website"]
```

### `ci.yml` — pull requests to `main`

- Frontend dependency install, lint, and production build.
- Backend dependency install and Python compilation checks for both Lambda handlers.
- Terraform formatting checks.
- AWS and Azure Terraform **plans**, using dedicated pull-request identities over OIDC (where the workflow's trust conditions permit it).

### `deploy.yml` — push to `main` or manual dispatch

1. Build the React frontend using repository-provided Vite configuration variables.
2. Package both Python 3.12 Lambda functions on the runner.
3. Authenticate to AWS and Azure using **GitHub OIDC federation**.
4. Apply the Terraform configurations.
5. Publish the frontend build to the Azure Storage static website.

### How OIDC works here

- GitHub issues a short-lived OIDC token for each workflow run; no AWS access keys or Azure client secrets are stored in GitHub.
- **AWS:** IAM roles (managed in `infra/aws`) trust GitHub's OIDC provider, scoped to this repository and context, and are assumed by the workflow.
- **Azure:** user-assigned managed identities with **federated credentials** (managed in `infra/azure`) trust the same token, with role assignments granting only what deployment needs.
- Separate identities for pull requests (plan) and `main` (apply) keep PR workflows from holding deploy-level permissions.

> Do not place AWS access keys, Azure client secrets, Entra client secrets, or encryption keys in the repository.

---

## Analytics (GA4)

Google Analytics 4 is initialized in the frontend with `VITE_GA_MEASUREMENT_ID` using `react-ga4`.

| Event | When it fires |
| ----- | ------------- |
| Page view | When the user navigates between Dashboard, My Tasks, and Study Materials. |
| `task_created` | After the API successfully creates a task. |
| `material_uploaded` | After a file upload succeeds. |

Analytics calls are wrapped so failures (for example, blocked by an ad blocker) never interrupt normal application behavior. The measurement ID is public by design. No task content or file names are intended to be sent as event parameters.

---

## Security notes

- The API requires an Entra bearer token and validates signature, issuer, audience, expiry, tenant, and required delegated scope.
- DynamoDB partition keys derive from the authenticated Entra user ID, scoping every operation to the signed-in user.
- The uploads bucket is private; the browser gets only short-lived pre-signed upload URLs.
- Task titles and subjects are Fernet-encrypted; the key is in Secrets Manager and accessed through the Lambda execution role.
- Terraform state is remote, encrypted, versioned, and locked. State files and backups must never be committed.
- GitHub deployments use OIDC federation; there are no long-lived cloud credentials.
- Frontend `VITE_*` settings are public build-time configuration, not a place for secrets.

---

## Operational notes

- AWS region: `eu-north-1`
- Azure region: `swedencentral`
- Local Vite origin allowed by API Gateway: `http://localhost:5173`
- The production frontend origin is set through the AWS Terraform variables and API Gateway CORS settings.
- Uploaded files live in S3; DynamoDB stores user-scoped metadata and processing status.

---

## Troubleshooting

**CORS error on localhost**
Confirm Vite is running at exactly `http://localhost:5173` and that this origin is in the API Gateway HTTP API CORS configuration. If Vite picked another port, update the allowed origin and apply the Terraform change.

**Sign-in works but API calls return 401 or 403**
Check the requested scope, tenant ID, API application client ID, and the Entra app registrations. A `401` indicates an invalid or expired token; a `403` can indicate a missing bearer token, tenant mismatch, or missing required scope.

**Entra redirect or `AADSTS` redirect-URI error**
Make sure the exact redirect URI (for example `http://localhost:5173/redirect.html` and the production equivalent) is registered on the **frontend SPA** app registration.

**Terraform proposes unexpected Lambda updates**
Compare locally built ZIPs with the deployed package hashes. The GitHub Actions workflow uses a controlled Linux packaging process; don't apply an unexpected Lambda update just to clear a local plan difference.

**`terraform init` fails or state lock errors**
Verify the backend bucket, key, and region match your configuration and that your credentials can access the state bucket. With `use_lockfile = true`, a stale `.tflock` object can remain after an interrupted run; confirm no run is active before removing it or using a force-unlock.

**An uploaded file stays in a processing state**
Check the S3 object-created notification, the file-processor Lambda's CloudWatch logs, its DynamoDB permissions, and the file's metadata record. The expected terminal status is `PROCESSED` or `FAILED`.

**No events in GA4**
Confirm `VITE_GA_MEASUREMENT_ID` was set at build time (it's compiled in), disable ad/tracker blockers, and check GA4's DebugView. Standard reports can take a while to populate.

---

## External configuration dependencies

Cloud resources are managed as code, but a few integrations are configured outside Terraform:

| Dependency | What to configure | Consumed by |
| ---------- | ----------------- | ----------- |
| **Microsoft Entra ID app registrations** | Frontend SPA registration, backend API registration, exposed delegated scope `access_as_user`, local and production redirect URIs. | Tenant ID and API client ID go to Terraform; tenant, frontend client ID, and scope go to the frontend build. |
| **Google Analytics 4 property** | Create or select a property and copy its measurement ID. | `VITE_GA_MEASUREMENT_ID` |
| **GitHub repository settings** | Repository variables consumed by the workflows. | `ci.yml`, `deploy.yml` |
| **Terraform state bucket** | Created by `infra/bootstrap`; must exist before the AWS and Azure configs can use the remote backend. | All three Terraform configurations |

The AWS IAM OIDC roles, Azure managed identities, federated credentials, and cloud role assignments are managed by Terraform; only the GitHub-side variables remain repository configuration. These are integration dependencies, not additional compute or storage. Record any other manually created cloud resources here, with the reason they live outside Terraform.

---

## Project scope

StudyVault currently provides **study-task management** and **private study-material storage** with **event-driven file-integrity processing**.

It does **not** currently provide document text extraction, OCR, AI-generated summaries, or antivirus scanning.

## Hardening update

Uploads use an S3 POST policy with a 1–20 MiB size range. New incomplete upload metadata expires after 24 hours via DynamoDB TTL (deletion is asynchronous); completed and failed records retain their metadata. Existing incomplete records are not backfilled. API list queries paginate internally and omit storage keys. GA4 task events omit the subject. The API stage has default throttling. The encryption secret accepts either the existing single Fernet key or a JSON array of keys (newest first); do not remove old keys until all ciphertext has been migrated. Warm Lambda environments cache keys.
