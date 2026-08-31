# App Store review notes — Lumistora

Paste this into App Store Connect → "Notes for Review", trimmed to your specifics.

---

Lumistora is an on-device AI photo organizer. Photos and their detected metadata
are stored locally on the device. Users can **share a "capsule"** (a set of photos)
**in-app** with another user, addressed by that user's unique @username. Nothing is
sent to any external messaging app.

**Identity:** Users verify a **phone number** (SMS one-time code) and choose a unique
**@username**. Sign in with Apple can optionally be linked for account recovery. The
app is fully usable before signing in; identity is only required to share/receive.

**Test credentials for review:** please add a Firebase test phone number + fixed code
here, e.g. phone `+1 650-555-1234`, code `123456` (configured in Firebase
Authentication → Sign-in method → Phone → "Phone numbers for testing"). Two test
numbers let the reviewer send a capsule from one to the other on two simulators.

**How sharing works (and how to test it):**
1. Open a capsule → Share → verify phone + pick a username (first time) → enter the
   recipient's @username → Send.
2. The capsule is end-to-end encrypted on device and its content key is wrapped to the
   recipient's public key; only an encrypted blob + an opaque wrapped key are uploaded.
3. On the recipient account: Settings → **Inbox** → open the capsule → **Accept &
   open** → it is decrypted locally and imported. Report/Block/Decline are available
   before accepting.

**User-generated content safety (Guideline 1.2):** Sharing photos between users is
UGC. We provide:
- A **EULA/Terms** the user must accept before their first share or receive.
- An **Inbox with accept/decline** so recipients preview the sender before importing.
- **Report content** and **Block user** on every incoming capsule (blocked senders
  cannot deliver — the server refuses shares to users who blocked them).
- A reports pipeline reviewed within 24 hours; offending content/users are removed.

**Account deletion (Guideline 5.1.1(v)):** Settings → Account → Delete account
permanently deletes the account, the username reservation, any active shares, and all
local data.

**Privacy:** No location is collected. Analytics are first-party only (Firebase
Analytics), not used for cross-app tracking, so no ATT prompt is shown.

**App integrity:** Backend calls require Firebase App Check (App Attest).

Thank you for reviewing.
