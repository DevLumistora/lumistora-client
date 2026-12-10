# Firebase data layer — rules, TTL & lifecycle

One-time setup for the Firestore + Cloud Storage that back the Capsule Share
service. These rules lock clients out of share data entirely; the service's
Admin SDK is the only writer.

## Prerequisites

```bash
npm install -g firebase-tools
firebase login
firebase projects:list
```

Enable **Firestore** (Native mode) and **Cloud Storage** once in the Firebase
console if not already done.

## Deploy rules

```bash
cd backend/firebase
firebase deploy --project lumistora-prod \
  --only firestore:rules,storage,firestore:indexes
```

## Auto-expiry (no running code, no cost)

**1. Firestore TTL on `shares.expiresAt`** — deletes expired share records
(accept/decline/revoke shorten `expiresAt` so picked-up shares purge within ~1h).
The `firestore.indexes.json` requests it; if the CLI version doesn't apply TTL,
set it directly:

```bash
gcloud firestore fields ttls update expiresAt \
  --collection-group=shares --enable-ttl \
  --project=lumistora-prod
```

Use the same TTL field for the server-only feedback delivery records. It removes
the message and provider diagnostic after `FEEDBACK_RETENTION_DAYS` (30 days by
default):

```bash
gcloud firestore fields ttls update expiresAt \
  --collection-group=feedback --enable-ttl \
  --project=lumistora-prod
```

**2. Storage lifecycle** — deletes ciphertext blobs after 15 days (longer than
the 14-day default pending-share TTL, so revoke/expiry/decline happens first and
an unaccepted share stays openable until it expires):

```bash
gcloud storage buckets update gs://lumistora-prod.firebasestorage.app \
  --lifecycle-file=storage.lifecycle.json \
  --project=lumistora-prod
```

## Photo comments indexes and retention

The comments release adds folder/photo pagination indexes, a grant lookup index,
and a collection-group membership index to `firestore.indexes.json`. Deploy and
wait for these indexes to become ready before deploying the comments API. Direct
client access to discussions, memberships, comments, grants and post throttles
remains denied. Enable TTL on `storyLightGrants.expiresAt` for pending/revoked
invitations; accepted grants remove that field and remain durable. See
[the comments design](../capsule-service/COMMENTS.md) for the data lifecycle.

## App Check enforcement

In the Firebase console → App Check:
- Register the iOS app with the **App Attest** provider.
- **Enforce** App Check for Cloud Storage (and Authentication if available).
- The Capsule Share service enforces App Check itself via `APP_CHECK_ENFORCE`.

## Verify the lockdown

In the Firestore/Storage **Rules Playground**, confirm an authenticated client
is **denied** reads on `shares/*`, may `get` (but not `list` or write)
`usernames/{handle}`, and can only write `shares/{ownUid}/*` in Storage. That
denial is the whole point — never relax it.
