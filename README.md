# Payment API – DevOps Home Assignment

> **Candidate:** Replace this stub with your README. Include:
> - How to run Terraform (init, backend config, plan/apply order).
> - How to obtain kubeconfig and run Helm locally.
> - How to trigger the GitHub Actions workflow and required secrets/variables.
> - Short architecture description (2–3 sentences).
> - Link to [Runbook](docs/runbook.md).
> - Exact Cloud Logging filter for payment API logs.
> - How tracing is set up and where to view traces.

See [assignment.md](assignment.md) for the full task description.

---

## Architecture
```
GitHub Actions
  ├─ hadolint (Dockerfile lint)    ← quality gate 1
  ├─ pytest   (unit tests)         ← quality gate 2
  ├─ docker build → Artifact Registry  (tag: $GITHUB_SHA)
  ├─ Trivy scan  (fail on HIGH/CRITICAL)
  └─ helm upgrade --install --atomic  (auto-rollback on failure)
                      │
             Private GKE cluster
             VPC-native · no public node IPs · REGULAR release channel
                      │
          ┌───────────┴────────────┐
          │   payment-api pod      │
          │   KSA ──(WI)──► GSA   │──► Secret Manager (API_KEY at runtime)
          └────────────────────────┘
                      │
       Cloud Logging · Cloud Trace · Cloud Monitoring uptime + alerts
```

Terraform applies three modules in order: `vpc` → `gke` → `iam`. The Kubernetes
Service Account is created by Terraform so the Workload Identity annotation is
present before the first pod starts. No secret value is stored in the image,
Helm values, or Terraform state.

---

## Prerequisites

| Tool | Min version |
|------|-------------|
| Terraform | 1.7 |
| gcloud CLI | latest |
| helm | 3.14 |
| kubectl | 1.29 |

---

## 1. Bootstrap – create the GCS state bucket
```bash
export PROJECT_ID="your-gcp-project-id"
export REGION="europe-west1"

gcloud storage buckets create "gs://tfstate-${PROJECT_ID}" \
  --project="${PROJECT_ID}" \
  --location="${REGION}" \
  --uniform-bucket-level-access
```

---

## 2. Terraform – init, plan, apply
```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars
vim terraform.tfvars   # fill in project_id, region, alert_email etc.

terraform init \
  -backend-config="bucket=tfstate-${PROJECT_ID}" \
  -backend-config="prefix=payment-api/state"
```

### First-time apply – two steps required

The Kubernetes provider resolves credentials from GKE cluster outputs.
On a brand-new project the cluster does not yet exist, so split the apply:

**Step 1 – infrastructure (VPC + GKE + Secret resource):**
```bash
terraform apply \
  -target=module.vpc \
  -target=module.gke \
  -target=google_secret_manager_secret.api_key \
  -var-file=terraform.tfvars
```

**Step 2 – application layer (IAM, KSA, Monitoring):**
```bash
terraform apply -var-file=terraform.tfvars
```

### Subsequent applies
```bash
terraform apply -var-file=terraform.tfvars
```

**Seed the secret value once after Step 1:**
```bash
echo -n "your-real-api-key" | \
  gcloud secrets versions add payment-api-key \
    --project="${PROJECT_ID}" --data-file=-
```

---

## 3. Get kubeconfig
```bash
gcloud container clusters get-credentials \
  $(terraform -chdir=terraform output -raw cluster_name) \
  --region $(terraform -chdir=terraform output -raw cluster_region) \
  --project "${PROJECT_ID}"
```

---

## 4. Run Helm locally
```bash
helm upgrade --install payment-api charts/payment-api \
  --namespace payment-api \
  --create-namespace \
  --values charts/payment-api/values-dev.yaml \
  --set image.repository="${REGION}-docker.pkg.dev/${PROJECT_ID}/payment-api/payment-api" \
  --set image.tag="<git-sha>" \
  --set env.GCP_PROJECT_ID="${PROJECT_ID}" \
  --atomic --timeout 5m

kubectl get pods -n payment-api
kubectl port-forward svc/payment-api 8080:8080 -n payment-api &
curl http://localhost:8080/health
```

---

## 5. GitHub Actions – required secrets & variables

### Repository Variables (`Settings → Secrets and variables → Actions → Variables`)

| Variable | Example | Description |
|----------|---------|-------------|
| `GCP_PROJECT_ID` | `my-project-123` | GCP project ID |
| `GCP_REGION` | `europe-west1` | GCP region |
| `GKE_CLUSTER_NAME` | `payment-api-cluster` | `terraform output cluster_name` |
| `TF_STATE_BUCKET` | `tfstate-my-project-123` | GCS bucket from step 1 |

### Repository Secrets (`Settings → Secrets and variables → Actions → Secrets`)

| Secret | Description |
|--------|-------------|
| `GCP_WIF_PROVIDER` | Full WIF provider resource name |
| `GCP_SA_EMAIL` | CI service account email |

### One-time Workload Identity Federation setup
```bash
gcloud iam workload-identity-pools create github \
  --project="${PROJECT_ID}" --location=global --display-name="GitHub Actions"

gcloud iam workload-identity-pools providers create-oidc github \
  --project="${PROJECT_ID}" --location=global \
  --workload-identity-pool=github \
  --attribute-mapping="google.subject=assertion.sub,attribute.repository=assertion.repository" \
  --issuer-uri="https://token.actions.githubusercontent.com"

gcloud iam service-accounts create github-actions \
  --project="${PROJECT_ID}" --display-name="GitHub Actions CI"

for ROLE in \
  roles/container.developer \
  roles/artifactregistry.writer \
  roles/storage.objectAdmin \
  roles/secretmanager.viewer; do
  gcloud projects add-iam-policy-binding "${PROJECT_ID}" \
    --member="serviceAccount:github-actions@${PROJECT_ID}.iam.gserviceaccount.com" \
    --role="${ROLE}"
done

REPO="your-org/your-repo"
PROJECT_NUMBER=$(gcloud projects describe "${PROJECT_ID}" --format='value(projectNumber)')
gcloud iam service-accounts add-iam-policy-binding \
  "github-actions@${PROJECT_ID}.iam.gserviceaccount.com" \
  --role=roles/iam.workloadIdentityUser \
  --member="principalSet://iam.googleapis.com/projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/github/attribute.repository/${REPO}"

# Paste this value into the GCP_WIF_PROVIDER secret
gcloud iam workload-identity-pools providers describe github \
  --workload-identity-pool=github --location=global \
  --project="${PROJECT_ID}" --format="value(name)"
```

---

## 6. Triggering the pipeline

| Event | What runs |
|-------|-----------|
| Push to `main` | hadolint → pytest → build+push → Trivy → Helm deploy **dev** |
| Pull request to `main` | hadolint → pytest → build only (no push, no deploy) |
| `workflow_dispatch` on `build-deploy.yml` | Choose `dev` or `staging` |
| Push to `main` with `terraform/**` change | `terraform plan` |
| Manual dispatch on `terraform.yml` | `terraform apply` |

---

## 7. Rollback strategy

`helm upgrade --install` uses `--atomic --timeout 5m`. Any pod failing readiness
triggers **automatic rollback** to the previous release. The `Diagnose rollback`
step logs `helm history` and pod events and exits 1.

Manual rollback:
```bash
helm rollback payment-api -n payment-api
```

---

## 8. Workload Identity binding

| Layer | Value |
|-------|-------|
| GCP Service Account | `payment-api-sa@<project>.iam.gserviceaccount.com` |
| IAM role | `roles/secretmanager.secretAccessor` on `payment-api-key` only |
| Kubernetes Service Account | `payment-api/payment-api-sa` |
| KSA annotation | `iam.gke.io/gcp-service-account: payment-api-sa@<project>.iam.gserviceaccount.com` |
| WI member | `serviceAccount:<project>.svc.id.goog[payment-api/payment-api-sa]` |

No secret value is stored in the image, Helm values, or Terraform state.

---

## 9. Cloud Logging – exact filter

Paste into **Logs Explorer** (`console.cloud.google.com/logs/query`):
```
resource.type="k8s_container"
resource.labels.cluster_name="payment-api-cluster"
resource.labels.namespace_name="payment-api"
resource.labels.container_name="payment-api"
```

Errors only: append `severity>=ERROR`.

---

## 10. Distributed tracing

`opentelemetry-sdk` + `opentelemetry-exporter-gcp-trace` sends spans to
**Cloud Trace** via Workload Identity — no credentials in code.

- Every HTTP request → root span via `FlaskInstrumentor`.
- `POST /payments` → child span `create_payment` with `payment.amount` attribute.

**View traces:**
1. Open **Cloud Trace** → `console.cloud.google.com/traces/list`
2. Filter: `service.name = "payment-api"`
3. Click any trace for the span waterfall.

---

## Runbook

See **[docs/runbook.md](docs/runbook.md)** for the step-by-step "API returns 5xx"
incident response procedure.