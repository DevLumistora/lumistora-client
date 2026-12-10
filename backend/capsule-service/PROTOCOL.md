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
Account deletion removes that directory entry and creates a server-only handle
tombstone, so cached recipients cannot be sent new Story Lights and a deleted
handle can never be reassigned to a different account.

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

The manifest also carries `allowsDownloads` (boolean). New shares default to
`false` unless the sender enables **Allow downloads**. Missing permission on
legacy bundles is treated as read-only by updated clients. This setting controls
saving received photos to the photo library, separately from `isReadOnly`, which
continues to identify received albums. Received albums cannot be shared again.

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
   - Body: `{ shareId, recipientUsername, sizeBytes, sha256, wrappedKey, label?, itemCount?, ttlHours?, allowsDownloads?, sourceAlbumId?, imageIds? }`
   - 201 → `{ shareId, recipientUsername, status: "pending", expiresAt }`
   - Errors: `NOT_FOUND` (no such user), `FORBIDDEN` (blocked / sender has no
     username), `SHARE_UNAVAILABLE` (recipient account was deleted),
     `INVALID_REQUEST` (self-share, bad blob).

## 4. Receive (recipient)

1. `GET /v1/inbox` → `{ items: [{ shareId, senderUsername, label, itemCount,
   sizeBytes, createdAt, expiresAt, allowsDownloads, discussionId }] }` (pending, unexpired, newest first).
2. `POST /v1/shares/{shareId}/accept`
   → `{ ticket, downloadPath, ticketTtlSeconds, sizeBytes, sha256, wrappedKey,
        senderUsername, label, itemCount, allowsDownloads, discussionId }`.
3. `GET /v1/shares/{shareId}/blob?ticket=<ticket>` (App Check) → streams `blob`.
   Verify `SHA-256(blob) == sha256`, unwrap `CK` with the device private key +
   `wrappedKey.epk`, decrypt, parse `SCAP1`, import as a **received capsule**
   (read-only origin).
4. `POST /v1/shares/{shareId}/decline` → server deletes the blob and marks declined.

Accept shortens the share's TTL so the ciphertext is purged shortly after pickup.

The service validates `allowsDownloads` as a boolean and defaults it to `false`.
Inbox and accept responses expose the stored permission for receiver UI. The
client requires explicit permission inside the encrypted manifest and honors
an explicit API denial; API metadata alone can never grant downloads. Import
persists the permission in Core Data, and the Photos exporter checks it before
reading images or requesting Photos access. The versioned local model migrates
existing received albums to read-only; owned albums remain downloadable.

Deploy the service with the updated iOS client. This is an in-app export control,
not DRM: older clients do not enforce this setting, and screenshots or modified
clients cannot be prevented by an export permission.

## 5. Other endpoints

Photo comments use a durable shared conversation, separate from encrypted
transfer records. Updated senders include the source folder UUID and stable
photo IDs; accepting joins the sender and all other accepted recipients. See
[comment architecture and API](COMMENTS.md) for pagination, access controls,
retention, privacy and rollout details. Comment text is server-readable; the
zero-knowledge encryption guarantee above applies to photo bundles.

### Live Story Light photos

Accepted members can contribute an encrypted photo to the owner's Story Light.
The client encrypts the JPEG with a new AES key, uploads the ciphertext to
`POST /v1/story-lights/{threadId}/photos/{photoId}/blob`, obtains active member
public keys from `GET /v1/story-lights/{threadId}/members`, wraps the key for
each member, then registers `{sizeBytes, sha256, wrappedKeys}` at
`POST /v1/story-lights/{threadId}/photos/{photoId}`. Registration checks the
current member set and the 10-photo quota in a Firestore transaction. A changed
member set requires the client to fetch keys again and retry registration.

`GET /v1/story-lights/{threadId}/photos?cursor=...` returns up to 100 photo
records and `nextCursor`. Each record includes a per-caller wrapped key, or a
deletion tombstone. Members download ciphertext through
`GET /v1/story-lights/{threadId}/photos/{photoId}/blob` and verify its digest
before decrypting. Only the owner may call
`DELETE /v1/story-lights/{threadId}/photos/{photoId}` or
`DELETE /v1/story-lights/{threadId}`. Both deletions leave tombstones so other
members remove local copies during sync. `GET /v1/story-lights/{threadId}/status`
reports whether the album is active or deleted.

An invitation records the current photo revision. If the album changes before
acceptance, acceptance returns `SHARE_UNAVAILABLE`; the owner must refresh and
send a new snapshot. This prevents a new member from joining without keys to
photos added after their snapshot was encrypted. All live photo endpoints
require an authenticated active member and App Check.

- `GET /v1/shares/{shareId}` (sender) → status, recipient, expiry.
- `DELETE /v1/shares/{shareId}` (sender) → revoke + delete blob immediately.

## 6. Error codes

`UNAUTHENTICATED` · `APP_CHECK_FAILED` · `FORBIDDEN` (not recipient/sender, blocked,
no username) · `NOT_FOUND` · `SHARE_UNAVAILABLE` (expired / revoked / declined /
deleted recipient) ·
`INVALID_REQUEST` · `RATE_LIMITED` · `INTERNAL_ERROR`.
