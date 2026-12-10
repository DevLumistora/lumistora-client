# Story Light photo comments

## Product behavior

A Story Light has one conversation shared by its sender and all accepted
recipients, including future recipients. Every comment belongs to an individual
photo. The folder shows an expanded, collapsible feed of comments across all
photos. Selecting a comment opens the associated photo and its conversation,
with the selected comment highlighted even when it is outside the newest page.
The photo stays above the scrolling comments and the composer remains above the
keyboard. The original photo viewer has a **Photo comments** action as well.

The sender sees the same conversation in their original folder. Repeated sends
of that folder reuse the conversation. Different Story Lights remain isolated.
A recipient who has an older snapshot may see a comment for a photo that is no
longer on their device; the conversation still opens with an explicit photo
placeholder. No attempt is made to reconstruct missing photo bytes.

## Identity and persistence

- The sender's persistent `AlbumEntity.id` is the discussion UUID. A new share
  includes `sourceAlbumId` and up to 100 unique photo UUIDs in the API request;
  the same folder ID travels inside the encrypted manifest.
- Import retains `AlbumEntity.sourceAlbumId` and `ImageEntity.sourceImageId`.
  Local Core Data image UUIDs stay separate, so receiving multiple copies never
  duplicates local object identities. Never map comments by photo index/name.
- `storyLightThreads/{folderUUID}` stores the immutable owner and creation time.
- `storyLightThreads/{folderUUID}/storyLightMembers/{uid}` stores active access.
  One membership document per person avoids an ever-growing participants array.
- `storyLightThreads/{folderUUID}/photos/{photoUUID}` registers shared photos.
- `storyLightGrants/{shareUUID}` records each invitation. Accepting activates it
  and adds membership atomically with share acceptance. Pending/revoked grants
  expire; accepted grants and comments survive the short-lived transfer TTL.
  Revoking a copy removes membership only if no other accepted grant remains.
- `storyLightComments/{clientUUID}` stores the thread/photo IDs, author UID and
  username snapshot, text, deletion flag and server-assigned creation timestamp.
  No comment array or counter is rewritten on the folder document.

The current Core Data model adds optional comment identity fields through
lightweight migration, while `LumistoraDownloads` preserves the previous model
as a migration source. Old received copies lack a trustworthy folder mapping; they show an
unavailable message and must be shared again by an updated sender. Existing
owned folders become comment-enabled when next shared with the updated service.

## API and authorization

All routes use Firebase authentication, App Check and the existing request rate
limiter:

```
GET    /v1/story-lights/{folderUUID}/comments?imageId=&cursor=&focusId=
POST   /v1/story-lights/{folderUUID}/comments
       { id: clientUUID, imageId: photoUUID, text: "..." }
DELETE /v1/story-lights/{folderUUID}/comments/{commentUUID}
```

The list response contains `items`, `nextCursor`, and an optional
`focusedComment`. `imageId` narrows to a photo; omission gives the folder feed.
The focused comment must belong to the same authorized folder and photo.

Membership, both accounts' availability and owner/member block relationships
are checked on every request. Between other members, blocked authors are
filtered in both directions. Photo IDs must have been registered by a share.
Authors and the folder owner may delete comments; deletion leaves a contentless
tombstone so retrying an old request cannot resurrect it. The UI supports report
and block actions. Reports include the immutable comment ID for moderation.

Comments use TLS, Firebase storage encryption and server-enforced access. They
are **not end-to-end encrypted**. Photo bundles remain end-to-end encrypted;
comment text is a separate server-readable data class. This distinction must
be reflected in product privacy disclosures before release.

## Performance and reliability

- 30 comments per page, querying at most 31 to detect a next page.
- Indexed keyset pagination by creation timestamp and document ID; no offsets,
  full-history scans or large arrays on a shared hot document.
- Two composite indexes cover folder and photo feeds. Text indexing is disabled.
- Author block lookups are deduplicated and batched within each bounded page.
- The client renders lazy lists, fetches on open/foreground, supports explicit
  refresh and earlier pages, and refreshes every 30 seconds while visible. It
  pauses automatic refresh during composition, backgrounding, and viewing older
  pages. This is near-live polling, not realtime push.
- Post IDs are client-generated and retained across uncertain retries. A
  transaction rejects ID collisions and prevents duplicate sends. A server-only
  per-user throttle permits at most one new comment every two seconds across
  service instances. Maximum text length is 2,000 Unicode scalar values.
- The photo preview is downsampled off the main thread to 1,200 pixels.
- Account deletion marks the profile deleting before cleanup, preventing new
  transactions from posting/sharing concurrently. Owner deletion removes the
  discussion; recipient deletion removes their authored comments, memberships,
  grants and posting throttle. Cleanup queries use bounded batches and can retry.
- Large-account deletion currently runs in the account-deletion request. Move
  the same idempotent cleanup into a durable task queue if production volume
  approaches the service request timeout. Comment reads/writes already scale
  independently of the size of a folder's history.

## Release and validation

1. Deploy `backend/firebase/firestore.indexes.json` and wait for indexes to become
   ready; enable TTL on `storyLightGrants.expiresAt`.
2. Deploy the updated Capsule Share service.
3. Ship the updated iOS app. Update privacy disclosures for stored comments.
4. With two recipient accounts, verify accept → comment → shared folder feed →
   selected photo, restart persistence, paginated history, block/report, revoked
   membership, and both forms of account deletion against staging Firebase.

Run backend contract tests with `node --test test/*.test.js`. These use an
in-memory Firestore test double; they do not substitute for staging validation
of Firebase indexes, rules, transaction contention or multi-device delivery.
`StoryLightCommentTests` covers retry identity, draft preservation, pagination,
focused comments and composer limits. Run them in the iOS test target before release.
