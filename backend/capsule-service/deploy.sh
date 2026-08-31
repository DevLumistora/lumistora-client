#!/usr/bin/env bash
# Deploy the Lumistora Capsule Share service to Cloud Run.
# Same project/region as the other proxies.
set -euo pipefail

PROJECT_ID="${PROJECT_ID:-lumistora-prod}"
REGION="${REGION:-us-west1}"
SERVICE_NAME="${SERVICE_NAME:-capsule-service}"
RUN_SA="${RUN_SA:-lumistora-capsule-runtime@${PROJECT_ID}.iam.gserviceaccount.com}"

# Confirmed via GoogleService-Info.plist / Firebase console Storage page.
# Override with STORAGE_BUCKET=... if this project's bucket ever changes.
STORAGE_BUCKET="${STORAGE_BUCKET:-lumistora-prod.firebasestorage.app}"
FEEDBACK_FROM="${FEEDBACK_FROM:-Lumistora Feedback <feedback@lumistora.com>}"
FEEDBACK_TO="${FEEDBACK_TO:-dev@lumistora.com}"

REQUIRED_SECRETS=(TICKET_SECRET)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

echo "==> Lumistora Capsule Share service deploy"
echo "    Project: $PROJECT_ID"
echo "    Region:  $REGION"
echo "    Service: $SERVICE_NAME"
echo "    Bucket:  $STORAGE_BUCKET"
echo "    Runtime: $RUN_SA"
echo ""

if ! command -v gcloud >/dev/null 2>&1; then
  echo "ERROR: gcloud CLI not found. Install: https://cloud.google.com/sdk/docs/install"
  exit 1
fi

gcloud config set project "$PROJECT_ID" >/dev/null

# 1) Ensure HMAC secrets exist (auto-generate strong random values if missing).
for SECRET_NAME in "${REQUIRED_SECRETS[@]}"; do
  if ! gcloud secrets describe "$SECRET_NAME" --project="$PROJECT_ID" >/dev/null 2>&1; then
    echo "==> Secret '$SECRET_NAME' not found — creating a random 48-byte value..."
    openssl rand -base64 48 | tr -d '\n' \
      | gcloud secrets create "$SECRET_NAME" --data-file=- --project="$PROJECT_ID"
  fi
  if [[ -z "$(gcloud secrets versions list "$SECRET_NAME" --project="$PROJECT_ID" \
    --filter='state:ENABLED' --limit=1 --format='value(name)')" ]]; then
    echo "ERROR: Secret '$SECRET_NAME' has no enabled version."
    exit 1
  fi
done

# Resend is optional so sharing deployments remain available before email is
# configured. Once the secret exists, every subsequent deploy keeps it mounted.
SECRET_MAPPINGS="TICKET_SECRET=TICKET_SECRET:latest"
if gcloud secrets describe RESEND_API_KEY --project="$PROJECT_ID" >/dev/null 2>&1 \
  && [[ -n "$(gcloud secrets versions list RESEND_API_KEY --project="$PROJECT_ID" \
    --filter='state:ENABLED' --limit=1 --format='value(name)')" ]]; then
  echo "==> Resend feedback delivery enabled"
  gcloud secrets add-iam-policy-binding RESEND_API_KEY \
    --project="$PROJECT_ID" \
    --member="serviceAccount:${RUN_SA}" \
    --role="roles/secretmanager.secretAccessor" --quiet >/dev/null 2>&1 || true
  SECRET_MAPPINGS="${SECRET_MAPPINGS},RESEND_API_KEY=RESEND_API_KEY:latest"
else
  echo "==> RESEND_API_KEY not configured; direct feedback email will remain disabled"
fi

echo "==> Granting runtime service account access to secrets, Firestore, Storage..."
for SECRET_NAME in "${REQUIRED_SECRETS[@]}"; do
  gcloud secrets add-iam-policy-binding "$SECRET_NAME" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:${RUN_SA}" \
    --role="roles/secretmanager.secretAccessor" --quiet >/dev/null 2>&1 || true
done
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
  --member="serviceAccount:${RUN_SA}" --role="roles/datastore.user" \
  --quiet >/dev/null 2>&1 || true
gcloud storage buckets add-iam-policy-binding "gs://${STORAGE_BUCKET}" \
  --member="serviceAccount:${RUN_SA}" --role="roles/storage.objectUser" \
  --project="$PROJECT_ID" \
  --quiet >/dev/null 2>&1 || true
# Required to verify Firebase App Check / ID tokens via the Admin SDK.
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
  --member="serviceAccount:${RUN_SA}" --role="roles/firebaseauth.admin" \
  --quiet >/dev/null 2>&1 || true

echo "==> Enabling required APIs (idempotent)..."
gcloud services enable run.googleapis.com secretmanager.googleapis.com \
  cloudbuild.googleapis.com firestore.googleapis.com firebaseappcheck.googleapis.com \
  --project="$PROJECT_ID" --quiet

echo "==> Deploying to Cloud Run (this may take a few minutes)..."
gcloud run deploy "$SERVICE_NAME" \
  --project="$PROJECT_ID" \
  --region="$REGION" \
  --source=. \
  --service-account="$RUN_SA" \
  --allow-unauthenticated \
  --set-secrets="${SECRET_MAPPINGS}" \
  --set-env-vars="STORAGE_BUCKET=${STORAGE_BUCKET},APP_CHECK_ENFORCE=true,DEFAULT_TTL_HOURS=336,MAX_TTL_HOURS=720,MAX_BLOB_BYTES=52428800,FEEDBACK_FROM=${FEEDBACK_FROM},FEEDBACK_TO=${FEEDBACK_TO},FEEDBACK_RETENTION_DAYS=30" \
  --quiet

echo "==> Ensuring public invocation..."
gcloud run services update "$SERVICE_NAME" \
  --project="$PROJECT_ID" --region="$REGION" --no-invoker-iam-check --quiet \
  2>/dev/null || echo "    (Set --no-invoker-iam-check manually if health check 403s.)"

SERVICE_URL="$(gcloud run services describe "$SERVICE_NAME" \
  --project="$PROJECT_ID" --region="$REGION" --format='value(status.url)')"

echo ""
echo "==> Deployed: $SERVICE_URL"
echo "==> Health check:"
curl -s "$SERVICE_URL/health" || true
echo ""
echo ""
echo "Point the iOS app at this URL via Config.plist 'CapsuleServiceURL'."
echo "Remember to deploy Firestore + Storage rules from ../firebase (see README)."
