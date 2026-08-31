# bookql

GraphQL API over Binance public order books. Also a **playbook**: app → container → GKE Autopilot → GitHub Actions, so you can copy the same steps on the next project.

Local:

```
cargo run
```

Open http://127.0.0.1:8080/graphql (not `0.0.0.0`, not `https`). Query:

```graphql
{
  orderBook(symbol: "BTCUSDT", limit: 20) {
    symbol
    lastUpdateId
    bids { price quantity }
    asks { price quantity }
  }
}
```

`GET /healthz` is the probe. GraphiQL wants GraphQL, not JSON.

This project’s GCP names (replace these on a new project):

| Thing | Value |
| --- | --- |
| GCP project | `bookql` |
| Region | `asia-south1` |
| Staging cluster | `bookql` |
| Prod cluster | `bookql-prod` |
| Artifact Registry repo | `bookql` |
| GitHub repo | `RoaringKitty-lab/bookql` |
| Image | `asia-south1-docker.pkg.dev/bookql/bookql/bookql` |

---

## Summary

**You write:** app, `Dockerfile`, `k8s/` YAML, GitHub workflow.

**Google runs:** machines (Autopilot). You never pick node pools.

**GitHub Actions:** tests on PRs; on `main` builds **one** image tagged with the git SHA, pushes it, deploys **staging**. Prod is a manual promote of **that same SHA**.

**Trust:** `scripts/setup-wif.sh` is a **one-time** `gcloud` setup. It is not run on PRs. It tells GCP: only Actions from `RoaringKitty-lab/bookql` may act as `github-actions@bookql`. Copying `WIF_PROVIDER` / `WIF_SA` into another repo does not grant access.

---

## Why each layer exists

1. **Rust app** — GraphQL in, Binance HTTP out. Listen `0.0.0.0:$PORT` so Kubernetes can reach it. `/healthz` so probes work. SIGTERM shutdown so rolling updates finish in-flight requests.
2. **Dockerfile** — Autopilot runs a container, not `cargo run`. Two stages: compile, then a small image with CA certs (HTTPS to Binance). User `65532` matches the Deployment.
3. **Artifact Registry** — private image store. Not Docker Hub. GKE in this project can pull; strangers cannot.
4. **Deployment** — keep 2 copies running. Sets image, CPU/memory (Autopilot **bills requests**), probes.
5. **Service `LoadBalancer`** — public IP. Port 80 outside → named port `http` (8080) on the Pod. Splits TCP across Ready Pods.
6. **Two clusters** — a bad staging deploy cannot take prod down. Same YAML, different machines and IPs.
7. **GitHub Actions** — no SSH. Build once, promote the digest.
8. **Workload Identity** — no JSON key in GitHub. GCP checks a GitHub-signed token and the repo name.

---

## Playbook: repeat this on another project

Set names **once**, then paste the commands. Words in `UPPER_CASE` below are those names. bookql’s values are already filled in; change them for a new app.

```
PROJECT=bookql
REGION=asia-south1
REPO=bookql          # Artifact Registry repository name (the image store)
STAGING=bookql       # staging Autopilot cluster name
PROD=bookql-prod     # prod Autopilot cluster name
APP=bookql           # app / Deployment / Service name
GITHUB_REPO=RoaringKitty-lab/bookql
```

Keep this order.

### 0. App (do this first)

- HTTP server on `0.0.0.0`, port from `PORT` (default 8080).
- `GET /healthz` returns 200.
- Graceful shutdown on SIGINT and SIGTERM.
- Prove it locally (`cargo run` / GraphiQL).

### 1. GCP CLI

```
brew install --cask google-cloud-sdk
gcloud init
gcloud components install kubectl gke-gcloud-auth-plugin
```

Turn **billing** on.

```
gcloud config set project $PROJECT
gcloud config set compute/region $REGION
```

### 2. APIs, image repo, staging cluster

`$REPO` is only the Artifact Registry name. `$STAGING` is only the cluster name. They can be the same word (`bookql`); they are still two different GCP objects.

```
gcloud services enable container.googleapis.com artifactregistry.googleapis.com compute.googleapis.com
gcloud artifacts repositories create $REPO --repository-format=docker --location=$REGION
gcloud container clusters create-auto $STAGING --region=$REGION
gcloud auth configure-docker $REGION-docker.pkg.dev
```

`create-auto` = Autopilot (Google owns nodes). First Pods stay `Pending` until machines boot.

### 3. First deploy by hand (optional, good for learning)

On a Mac, GKE needs `linux/amd64`. Image path is `$REGION-docker.pkg.dev/$PROJECT/$REPO/$APP:v1` (registry host / GCP project / Artifact Registry repo / image name).

```
docker build --platform linux/amd64 -t $REGION-docker.pkg.dev/$PROJECT/$REPO/$APP:v1 .
docker push $REGION-docker.pkg.dev/$PROJECT/$REPO/$APP:v1
gcloud container clusters get-credentials $STAGING --region $REGION
kubectl apply -f k8s/
kubectl get svc $APP -w
```

When `EXTERNAL-IP` appears: `http://EXTERNAL-IP/graphql`.

**Deployment vs Service:** Deployment **runs** copies. Service **exposes** them. `selector: app: $APP` must match Pod labels.

**Ports:** `containerPort` is a **number** for Kubernetes. `env PORT` is a **quoted string** (`"8080"`). The process reads `PORT`. Do not YAML-alias an int into `env.value` — apply fails (`cannot convert int64 to string`).

**Image line** is private (Artifact Registry). The LoadBalancer IP is public.

### 4. Prod cluster (one-time)

This repo: `./scripts/create-prod-cluster.sh`  
Or:

```
gcloud container clusters create-auto $PROD --region=$REGION --project=$PROJECT
```

Empty until the first `kubectl apply` (Actions or by hand). Autopilot with **zero nodes** and `FailedScheduling` on system pods is normal until a Deployment exists. There is **no** `k8s/deployment-prod.yaml`. `k8s/` is applied to whichever cluster the job’s `cluster_name` selects.

Prod does **not** run on push to `main`. GitHub → Actions → `deploy` → **Run workflow**. If Environment `production` has required reviewers, approve the job or it sits waiting.

### 5. GitHub → GCP (one-time)

This repo: edit `PROJECT_ID` and `GITHUB_REPO` at the top of `scripts/setup-wif.sh`, then `./scripts/setup-wif.sh`.

That creates a pool, a GitHub OIDC provider **locked to `$GITHUB_REPO`**, and service account `github-actions@$PROJECT` with image-push and GKE rights.

GitHub → repo **Settings → Secrets and variables → Actions → Variables** (repository variables, **not** Environment variables, **not** Secrets). The script prints the two values. Shape:

- `WIF_PROVIDER` = `projects/<project-number>/locations/global/workloadIdentityPools/github-pool/providers/github`
- `WIF_SA` = `github-actions@$PROJECT.iam.gserviceaccount.com`

The `build` job has no `environment:`, so Environment variables never reach it.

Settings → Environments: create `staging` (no approval) and `production` (required reviewers).

If auth fails with “must specify exactly one of workload_identity_provider or credentials_json”, the variables are empty or in the wrong place.

### 6. Workflow

Copy `.github/workflows/deploy.yml`. Change `IMAGE`, `GCP_REGION`, `GCP_PROJECT`, and the two `cluster_name` fields to `$REGION-docker.pkg.dev/$PROJECT/$REPO/$APP`, `$REGION`, `$PROJECT`, `$STAGING`, `$PROD`.

Behaviour:

| Event | Jobs |
| --- | --- |
| Pull request | `test` (`cargo test`) |
| Push to `main` | `test` → `build` → `deploy-staging` |
| Actions → Run workflow | `deploy-prod` only, image `${IMAGE}:${GITHUB_SHA}` (no rebuild) |

`kubectl apply -f k8s/` then `kubectl set image` so the running tag is the SHA, not `:v1` in YAML.

### 7. After you push

GitHub → **Actions**. Green staging: `kubectl get pods -l app=$APP` should show the SHA tag.

Prod: **Run workflow** on that commit, approve the `production` environment.

---

## Repo map

| Path | Role |
| --- | --- |
| `src/main.rs` | HTTP + GraphQL + shutdown |
| `src/schema.rs` | `orderBook` query |
| `src/binance.rs` | Binance depth HTTP |
| `Dockerfile` | Image for Autopilot |
| `.dockerignore` | Keep `target/` and `.git` out of the build |
| `k8s/deployment.yaml` | Pods |
| `k8s/service.yaml` | Public IP |
| `.github/workflows/deploy.yml` | CI/CD |
| `scripts/setup-wif.sh` | One-time GCP trust for GitHub |
| `scripts/create-prod-cluster.sh` | One-time prod cluster |

---

## Mistakes we already made (do not repeat)

- Browser URL: `http://127.0.0.1:8080/graphql`, not `0.0.0.0` and not `https`.
- GraphiQL left pane is a GraphQL query, not `{"symbol":"..."}`. Binance spot is `BTCUSDT`.
- `WIF_*` are **repository Variables**. Putting them in Secrets or Environment variables breaks `build`.
- `PORT` env must be `"8080"` (string). `*APP_PORT` as an int breaks `kubectl apply`.
- Do not rebuild the image for prod. Promote the SHA from staging.
- `setup-wif.sh` is not part of the pipeline. GCP does **not** trust GitHub until you run it (or the same `gcloud` commands) as a project owner.
