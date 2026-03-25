# Runbook: API returns 5xx

> **Candidate:** Replace this stub with your runbook. Required:
> - 3–5 concrete steps (exact Cloud Logging filter, exact metric/chart names in Cloud Monitoring, what to check in GKE: pod status, events, recent rollout).
> - One escalation or remediation hint (e.g. if pods are CrashLoopBackOff, check Secret Manager access and Workload Identity).

**Service:** `payment-api` | **Namespace:** `payment-api` | **Cluster:** `payment-api-cluster`

Quick triage:
```
5xx alert fires
  ├─ Pods NOT Running?          → Step 2 (pod status)
  ├─ Recent deploy in last 30m? → Step 4 (rollback)
  └─ Pods Running, no recent deploy → Step 1 (logs)
```

## 1. Check pod status
```bash
gcloud container clusters get-credentials payment-api-cluster \
  --region europe-west1 --project YOUR_PROJECT_ID

kubectl get pods -l app.kubernetes.io/name=payment-api -n payment-api
kubectl describe pod <pod-name> -n payment-api
kubectl logs -n payment-api -l app.kubernetes.io/name=payment-api --tail=100 --follow
kubectl logs -n payment-api <pod-name> --previous
```

| Status | Likely cause | Action |
|--------|-------------|--------|
| `CrashLoopBackOff` | Secret fetch failure · OOM · panic | → Step 5 |
| `Pending` | Insufficient node capacity | Check autoscaler |
| `ImagePullBackOff` | Wrong image tag or AR credentials | Check image tag |
| `Running` but 5xx | App-level error | → Step 2 (logs) |

## 2. Check logs

Exact Cloud Logging filter – paste into **Logs Explorer** (https://console.cloud.google.com/logs/query):

All payment-api logs:
```
resource.type="k8s_container"
resource.labels.cluster_name="payment-api-cluster"
resource.labels.namespace_name="payment-api"
resource.labels.container_name="payment-api"
```

Errors only:
```
resource.type="k8s_container"
resource.labels.cluster_name="payment-api-cluster"
resource.labels.namespace_name="payment-api"
resource.labels.container_name="payment-api"
severity>=ERROR
```

| Log message | Meaning | Action |
|-------------|---------|--------|
| `Failed to load secret` | Workload Identity / Secret Manager misconfiguration | → Step 5 |
| Python traceback | Application bug | Check recent commits; rollback |
| `OOMKilled` | Memory limit too low | Increase `resources.limits.memory`, redeploy |
| `[CRITICAL] WORKER TIMEOUT` | gunicorn worker killed | Check upstream dependencies |

## 3. Check metrics and alerts

Open **Cloud Monitoring**: https://console.cloud.google.com/monitoring

Alert policies:

| Policy name | Threshold |
|-------------|-----------|
| `payment-api: uptime check failure` | Failed ≥ 1 region for 60 s |
| `payment-api: high 5xx error rate (>5%)` | 5xx rate > 5% over 5 min |

Metrics Explorer queries:

Uptime check:
```
metric.type="monitoring.googleapis.com/uptime_check/check_passed"
resource.type="uptime_url"
```

HTTP request count by response code:
```
metric.type="loadbalancing.googleapis.com/https/request_count"
resource.type="https_lb_rule"
```
Group by `metric.label.response_code_class`.

Container restarts:
```
metric.type="kubernetes.io/container/restart_count"
resource.type="k8s_container"
resource.labels.container_name="payment-api"
```

## 4. Recent rollout
```bash
helm history payment-api -n payment-api
kubectl rollout history deployment/payment-api -n payment-api

# Rollback to previous Helm revision
helm rollback payment-api -n payment-api

# Rollback to specific revision
helm rollback payment-api <REVISION> -n payment-api

kubectl rollout status deployment/payment-api -n payment-api
```

## 5. Escalation / remediation

CrashLoopBackOff → verify Secret Manager and Workload Identity:
```bash
# 1. Check KSA annotation
kubectl get serviceaccount payment-api-sa -n payment-api -o yaml
# Must contain:
#   iam.gke.io/gcp-service-account: payment-api-sa@YOUR_PROJECT.iam.gserviceaccount.com

# 2. Confirm secret has at least one version
gcloud secrets versions list payment-api-key --project YOUR_PROJECT_ID

# 3. Confirm GSA has secretAccessor
gcloud secrets get-iam-policy payment-api-key --project YOUR_PROJECT_ID
# Must list: roles/secretmanager.secretAccessor → payment-api-sa@...

# 4. Confirm Workload Identity binding
gcloud iam service-accounts get-iam-policy \
  payment-api-sa@YOUR_PROJECT_ID.iam.gserviceaccount.com
# Must list: serviceAccount:YOUR_PROJECT.svc.id.goog[payment-api/payment-api-sa]

# 5. Live smoke-test from inside the cluster
kubectl run wi-test --rm -it --image=google/cloud-sdk:slim \
  --serviceaccount=payment-api-sa --namespace=payment-api \
  -- bash -c "gcloud secrets versions access latest --secret=payment-api-key"
# If this fails: re-run terraform apply -var-file=terraform.tfvars
```

OOMKilled:
```bash
helm upgrade payment-api charts/payment-api -n payment-api \
  --reuse-values --set resources.limits.memory=512Mi
```

ImagePullBackOff:
```bash
gcloud artifacts docker images list \
  europe-west1-docker.pkg.dev/YOUR_PROJECT_ID/payment-api/payment-api --include-tags
helm upgrade payment-api charts/payment-api -n payment-api \
  --reuse-values --set image.tag=<known-good-sha>
```

Escalation path:
1. On-call – steps 1–5, target ≤ 15 min.
2. Unresolved – page platform lead with `kubectl describe` + log query output.
3. Data integrity concern – escalate to payments domain team; no hotfix without sign-off.