#!/usr/bin/env bash
# Piece 3: second Autopilot cluster = production.
#
# Staging is the cluster we already have: `bookql`.
# This creates `bookql-prod` in the same project and region.
# Same k8s/ YAML applies to both. Different cluster = different machines and public IP.
#
# One-time. Safe to re-run: if the cluster exists, this exits 0.
set -euo pipefail

PROJECT_ID="bookql"
REGION="asia-south1"
CLUSTER="bookql-prod"

gcloud config set project "${PROJECT_ID}"

if gcloud container clusters describe "${CLUSTER}" \
  --region="${REGION}" --project="${PROJECT_ID}" >/dev/null 2>&1; then
  echo "cluster ${CLUSTER} already exists"
  exit 0
fi

# create-auto = Autopilot. Google owns the nodes.
gcloud container clusters create-auto "${CLUSTER}" \
  --region="${REGION}" \
  --project="${PROJECT_ID}"

echo "Prod cluster ready. Point kubectl at it with:"
echo "  gcloud container clusters get-credentials ${CLUSTER} --region ${REGION} --project ${PROJECT_ID}"
