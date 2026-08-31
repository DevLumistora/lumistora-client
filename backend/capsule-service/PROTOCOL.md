# Capsule share protocol (v2)

Contract between the iOS client and the Capsule Share service. The server is
**zero-knowledge**: it only ever sees ciphertext, an opaque wrapped key it cannot
open, and routing metadata. Sharing is **directed** — a capsule is addressed to one
recipient identified by `@username` and end-to-end encrypted to that recipient's
public key.

## 0. Identity & directory

Every user has:
- a **@username** (`^[a-z][a-z0-9_]{4,31}$`, unique, reserved words blocked), and
- an **X25519 key pair**. The private key never leaves the device (iOS Keychain);
  the public key is published to the directory.

```
POST /v1/register            { username, publicKey, displayName? }  → { username, publicKey }
GET  /v1/username/check?u=…                                         → { available, username }
GET  /v1/users/lookup?u=…                                           → { uid, username, displayName, publicKey }
DELETE /v1/account           (erase server-side account data)       → { status: "deleted" }
```

`publicKey` is `base64url(32-byte raw X25519 public key)`. `usernames/{username}`
is a public directory doc `{ uid, displayName, publicKey }` — any signed-in user may
`get` an exact handle (never `list`), and only this service writes it.

## 1. Capsule bundle (plaintext, before encryption)

A capsule is serialized into a single binary container, `SCAP1`:

```
"SCAP1\n"                         6 bytes  magic
manifestLength                    4 bytes  uint32 big-endian
manifest                          N bytes  UTF-8 JSON (see below)
image[0] bytes                    ...      raw JPEG, length = images[0].byteLength
image[1] bytes                    ...
...
```

`manifest` JSON carries `capsuleName`, `createdAt`, the sender's identity
(`senderId` = uid, `senderUsername`, `senderName`) — **inside the encrypted bundle
only**, so the receiver can attribute / block / report — and per-image metadata
(`searchableText`, `labels`, `objects`, `brands` with bounding boxes, `scenes`,
`colors`). Faces/person data are omitted. The receiver imports images + metadata
straight into Core Data — no re-indexing, so Vision cost on receive is zero.

## 2. Encryption (hybrid / directed E2E)

```
CK     = 32 random bytes (AES-256 content key)          // per capsule, never leaves devices
blob   = nonce(12) || AES-256-GCM(CK, SCAP1 bundle, aad="SCAP1") || tag(16)
sha256 = SHA-256(blob)

# Wrap CK to the recipient R:
E              = ephemeral X25519 key pair
shared         = X25519(E.private, R.publicKey)
wrapKey        = HKDF-SHA256(shared, info="lumistora/keywrap/v1", len=32)
wrappedKey.ct  = nonce(12) implicit in .n; AES-256-GCM(wrapKey, CK, aad = senderUid|recipientUid|shareId)
wrappedKey     = { epk: base64url(E.public), n: base64url(nonce12), ct: base64url(cipher+tag) }
```

The server stores `blob` (ciphertext) and `wrappedKey` (opaque). Only R's device,
holding R's private key, can derive `shared` → `wrapKey` → `CK` → the capsule.

## 3. Send (sender)

1. `shareId = UUID()`.
2. Upload `blob` via the Firebase Storage SDK to `shares/{senderUid}/{shareId}.bin`
   (contentType `application/octet-stream`). Storage rules enforce owner-only write
   and the size cap.
3. `POST /v1/shares`
   - Headers: `Authorization: Bearer <ID token>`, `X-Firebase-AppCheck: <token>`
   - Body: `{ shareId, recipientUsername, sizeBytes, sha256, wrappedKey, label?, itemCount?, ttlHours? }`
   - 201 → `{ shareId, recipientUsername, status: "pending", expiresAt }`
   - Errors: `NOT_FOUND` (no such user), `FORBIDDEN` (blocked / sender has no
     username), `INVALID_REQUEST` (self-share, bad blob).

## 4. Receive (recipient)

1. `GET /v1/inbox` → `{ items: [{ shareId, senderUsername, label, itemCount,
   sizeBytes, createdAt, expiresAt }] }` (pending, unexpired, newest first).
2. `POST /v1/shares/{shareId}/accept`
   → `{ ticket, downloadPath, ticketTtlSeconds, sizeBytes, sha256, wrappedKey,
        senderUsername, label, itemCount }`.
3. `GET /v1/shares/{shareId}/blob?ticket=<ticket>` (App Check) → streams `blob`.
   Verify `SHA-256(blob) == sha256`, unwrap `CK` with the device private key +
   `wrappedKey.epk`, decrypt, parse `SCAP1`, import as a **received capsule**
   (read-only origin).
4. `POST /v1/shares/{shareId}/decline` → server deletes the blob and marks declined.

Accept shortens the share's TTL so the ciphertext is purged shortly after pickup.

## 5. Other endpoints

- `GET /v1/shares/{shareId}` (sender) → status, recipient, expiry.
- `DELETE /v1/shares/{shareId}` (sender) → revoke + delete blob immediately.

## 6. Error codes

`UNAUTHENTICATED` · `APP_CHECK_FAILED` · `FORBIDDEN` (not recipient/sender, blocked,
no username) · `NOT_FOUND` · `SHARE_UNAVAILABLE` (expired / revoked / declined) ·
`INVALID_REQUEST` · `RATE_LIMITED` · `INTERNAL_ERROR`.
