#!/usr/bin/env bash
set -euo pipefail

PROJECT_ID="${PROJECT_ID:-lumistora-prod}"
REGION="${REGION:-us-west1}"
SERVICE_NAME="${SERVICE_NAME:-vision-proxy}"
RUN_SA="${RUN_SA:-lumistora-vision-runtime@${PROJECT_ID}.iam.gserviceaccount.com}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

echo "==> Deploying $SERVICE_NAME"
echo "    Project: $PROJECT_ID"
echo "    Region:  $REGION"
echo "    Runtime: $RUN_SA"

gcloud config set project "$PROJECT_ID" >/dev/null
gcloud iam service-accounts describe "$RUN_SA" --project="$PROJECT_ID" >/dev/null
gcloud services enable run.googleapis.com cloudbuild.googleapis.com \
  artifactregistry.googleapis.com vision.googleapis.com firebaseappcheck.googleapis.com \
  --project="$PROJECT_ID" --quiet

gcloud run deploy "$SERVICE_NAME" \
  --project="$PROJECT_ID" \
  --region="$REGION" \
  --source=. \
  --service-account="$RUN_SA" \
  --allow-unauthenticated \
  --set-env-vars="APP_CHECK_ENFORCE=true" \
  --quiet

gcloud run services update "$SERVICE_NAME" \
  --project="$PROJECT_ID" --region="$REGION" --no-invoker-iam-check --quiet \
  2>/dev/null || true

SERVICE_URL="$(gcloud run services describe "$SERVICE_NAME" \
  --project="$PROJECT_ID" --region="$REGION" --format='value(status.url)')"

echo "==> Deployed: $SERVICE_URL"
curl -fsS "$SERVICE_URL/health"
echo
