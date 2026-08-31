#!/usr/bin/env bash
# Piece 2: let GitHub Actions log into GCP without storing a JSON key.
#
# Workload Identity = GitHub proves "I am a run of RoaringKitty-lab/bookql"
# and GCP hands that run a short-lived token for service account github-actions@.
#
# After this script, set two GitHub Actions variables (Settings → Secrets and
# variables → Actions → Variables):
#   WIF_PROVIDER = projects/PROJECT_NUMBER/locations/global/workloadIdentityPools/github-pool/providers/github
#   WIF_SA       = github-actions@bookql.iam.gserviceaccount.com
#
# This script is safe to re-run. Some "already exists" errors are OK.
set -euo pipefail

PROJECT_ID="bookql"
GITHUB_REPO="RoaringKitty-lab/bookql"
SA_NAME="github-actions"
POOL_ID="github-pool"
PROVIDER_ID="github"

gcloud config set project "${PROJECT_ID}"
gcloud services enable \
  iam.googleapis.com \
  iamcredentials.googleapis.com \
  cloudresourcemanager.googleapis.com \
  sts.googleapis.com

PROJECT_NUMBER="$(gcloud projects describe "${PROJECT_ID}" --format='value(projectNumber)')"

# Pool = a bucket of external identities (here: GitHub).
if ! gcloud iam workload-identity-pools describe "${POOL_ID}" \
  --location=global --project="${PROJECT_ID}" >/dev/null 2>&1; then
  gcloud iam workload-identity-pools create "${POOL_ID}" \
    --location=global \
    --project="${PROJECT_ID}" \
    --display-name="GitHub Actions"
fi

# Provider = "these tokens come from GitHub". Condition locks it to this repo only.
if ! gcloud iam workload-identity-pools providers describe "${PROVIDER_ID}" \
  --location=global \
  --workload-identity-pool="${POOL_ID}" \
  --project="${PROJECT_ID}" >/dev/null 2>&1; then
  gcloud iam workload-identity-pools providers create-oidc "${PROVIDER_ID}" \
    --location=global \
    --workload-identity-pool="${POOL_ID}" \
    --project="${PROJECT_ID}" \
    --issuer-uri="https://token.actions.githubusercontent.com" \
    --attribute-mapping="google.subject=assertion.sub,attribute.repository=assertion.repository" \
    --attribute-condition="assertion.repository=='${GITHUB_REPO}'"
fi

# Service account = the GCP identity the workflow will act as.
if ! gcloud iam service-accounts describe "${SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com" \
  --project="${PROJECT_ID}" >/dev/null 2>&1; then
  gcloud iam service-accounts create "${SA_NAME}" \
    --project="${PROJECT_ID}" \
    --display-name="GitHub Actions bookql"
fi

# Allow this GitHub repo (via the pool) to impersonate that service account.
gcloud iam service-accounts add-iam-policy-binding \
  "${SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com" \
  --project="${PROJECT_ID}" \
  --role="roles/iam.workloadIdentityUser" \
  --member="principalSet://iam.googleapis.com/projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/${POOL_ID}/attribute.repository/${GITHUB_REPO}"

# What the workflow is allowed to do: push images, talk to GKE.
gcloud projects add-iam-policy-binding "${PROJECT_ID}" \
  --member="serviceAccount:${SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com" \
  --role="roles/artifactregistry.writer" \
  --condition=None

gcloud projects add-iam-policy-binding "${PROJECT_ID}" \
  --member="serviceAccount:${SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com" \
  --role="roles/container.developer" \
  --condition=None

echo
echo "Set these GitHub Actions variables:"
echo "  WIF_PROVIDER=projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/${POOL_ID}/providers/${PROVIDER_ID}"
echo "  WIF_SA=${SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"
echo
echo "GitHub → Settings → Secrets and variables → Actions → Variables"
