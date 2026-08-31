# Capsule Share service

Zero-knowledge Cloud Run service that lets one Lumistora user share a capsule
(a bundle of indexed photos + their object/brand metadata) **directly with another
user, addressed by @username**. The capsule is end-to-end encrypted on-device to the
recipient's public key; this service only ever stores ciphertext, an opaque wrapped
key it cannot open, and routing metadata.

See [`PROTOCOL.md`](./PROTOCOL.md) for the full client contract and crypto.

## Security model

- **Auth** — every `/v1` route requires a Firebase ID token (phone / Apple).
- **App integrity** — every request requires a Firebase App Check token
  (App Attest on iOS). Toggle with `APP_CHECK_ENFORCE` (keep `true` in prod).
- **Directed E2E** — the AES content key is wrapped to the *recipient's* X25519
  public key (X25519 → HKDF → AES-GCM). Only the recipient's device can open it;
  blobs are opaque ciphertext.
- **Username directory** — `usernames/{handle}` is public-`get`, no-`list`
  (no enumeration), server-write-only. Handles are reserved transactionally.
- **Least privilege** — clients have **no** direct Firestore/Storage access to
  `shares` (see `../firebase` rules). All privileged logic is in this service.
- **Download** — brokered by a short-lived, share-bound HMAC ticket issued on
  accept; no signed URLs / public objects.
- **Safety** — a share is refused if the recipient has blocked the sender; accept
  shortens retention so ciphertext is purged shortly after pickup.

## Endpoints

| Method | Path | Auth | Purpose |
| --- | --- | --- | --- |
| GET | `/health` | none | Liveness |
| POST | `/v1/register` | session + App Check | Claim @username + publish public key |
| GET | `/v1/username/check?u=` | session + App Check | Handle availability |
| GET | `/v1/users/lookup?u=` | session + App Check | Resolve handle → uid + public key |
| DELETE | `/v1/account` | session + App Check | Erase server-side account data |
| POST | `/v1/feedback` | session + App Check | Deliver an in-app support message |
| POST | `/v1/shares` | session + App Check | Create a directed share |
| GET | `/v1/inbox` | session + App Check | List incoming pending shares |
| POST | `/v1/shares/:id/accept` | session + App Check | Accept → wrapped key + ticket |
| POST | `/v1/shares/:id/decline` | session + App Check | Decline → delete blob |
| GET | `/v1/shares/:id` | session + App Check | Sender reads status |
| GET | `/v1/shares/:id/blob` | ticket + App Check | Stream ciphertext |
| DELETE | `/v1/shares/:id` | session + App Check | Revoke + delete blob |

## Configuration (env)

| Var | Default | Notes |
| --- | --- | --- |
| `STORAGE_BUCKET` | — | **Required.** Firebase Storage bucket |
| `TICKET_SECRET` | — | **Required secret.** Download-ticket HMAC key |
| `APP_CHECK_ENFORCE` | `true` | Disable only for local testing |
| `DEFAULT_TTL_HOURS` / `MAX_TTL_HOURS` | `336` / `720` | Pending-share lifetime |
| `MAX_BLOB_BYTES` | `52428800` | 50 MiB |
| `TICKET_TTL_SECONDS` | `300` | Download window |
| `RESEND_API_KEY` | — | Optional secret enabling direct feedback email |
| `FEEDBACK_FROM` | — | Verified sender, for example `Lumistora <feedback@lumistora.com>` |
| `FEEDBACK_TO` | `dev@lumistora.com` | Support inbox destination |
| `FEEDBACK_RETENTION_DAYS` | `30` | Retention of the server-only feedback delivery record |

### Enable direct feedback email

Resend's free tier currently supports 100 messages per day / 3,000 per month.
Verify `lumistora.com` in Resend, create an API key, and add it to Secret Manager:

```bash
printf '%s' 're_your_key' | gcloud secrets create RESEND_API_KEY --data-file=-
gcloud secrets add-iam-policy-binding RESEND_API_KEY \
  --member="serviceAccount:lumistora-capsule-runtime@lumistora-prod.iam.gserviceaccount.com" \
  --role="roles/secretmanager.secretAccessor"
```

The deploy script detects the secret automatically, mounts it, and uses
`Lumistora Feedback <feedback@lumistora.com>` by default. Override `FEEDBACK_FROM`
or `FEEDBACK_TO` when invoking the script if needed.
The endpoint is protected by Firebase Auth, App Check, the global API rate limit,
and an additional limit of five feedback messages per account per hour. Each
submission is saved server-side before Resend is called, so failed delivery is
auditable and a client retry reuses the same Resend idempotency key. Enable
Firestore TTL for `feedback.expiresAt` to remove those records after the chosen
retention period.

## Deploy

```bash
# One command. Auto-creates the ticket secret, grants IAM, deploys to Cloud Run.
./deploy.sh
```

Then deploy the data-layer rules and lifecycle once (see `../firebase/README.md`).

## Local run

```bash
npm install
STORAGE_BUCKET=your-bucket.appspot.com \
TICKET_SECRET=$(openssl rand -base64 48) \
APP_CHECK_ENFORCE=false \
GOOGLE_APPLICATION_CREDENTIALS=/path/to/sa.json \
npm start
```

`GET http://localhost:8080/health` → `{ "status": "ok" }`.

## Cost

Stays within Firebase free quotas for a beta: Firestore docs are tiny, Storage
blobs auto-expire via a bucket lifecycle rule, and Cloud Run scales to zero.
Set a $0 GCP budget alert as a backstop.
