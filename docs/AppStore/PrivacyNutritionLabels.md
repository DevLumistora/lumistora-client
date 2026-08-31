# App Store privacy nutrition labels — Lumistora

Fill these in App Store Connect → App Privacy. This reflects exactly what the
implemented app collects. Keep it accurate — mismatches cause rejections.

## Summary of data flows
- Photos & their AI metadata: **stored on device only.** Sent to the cloud **only**
  when the user explicitly shares a capsule, and then **end-to-end encrypted** to the
  recipient (the server cannot read them). Not used for tracking.
- Identity: a **phone number** (verified via SMS to create the account and let friends
  reach you by @username), a chosen **username**, a Firebase user ID, and — only if
  the user opts to link Apple — an Apple relay email/name.
- Minimal usage analytics: first-party, not linked to third-party advertising.

## Data types to declare

| Data type | Collected? | Linked to identity? | Used for tracking? | Purpose |
| --- | --- | --- | --- | --- |
| **Phone Number** | Yes | Yes | No | App Functionality (account verification, addressing shares) |
| **User ID** (Firebase uid + @username) | Yes | Yes | No | App Functionality, Analytics |
| **Email address** (Apple private relay, optional) | Yes | Yes | No | App Functionality (optional account link) |
| **Name** (optional, from Apple) | Yes | Yes | No | App Functionality (display) |
| **Photos** (only shared capsules, E2E encrypted) | Yes | Yes | No | App Functionality |
| **Product interaction / usage data** | Yes | Yes | No | Analytics, App Functionality |
| **Crash / diagnostics** (if you keep Firebase defaults) | Yes | No | No | App Functionality |
| **Coarse/precise location** | **No** | — | — | Not collected |
| **Contacts, search history, browsing** | **No** | — | — | Not collected (no contact-book upload) |

## Tracking (ATT)
- **No App Tracking Transparency prompt is required.** All analytics are
  first-party (Firebase Analytics) and are **not** shared with data brokers or used
  for cross-app/third-party advertising. Do **not** enable Google Analytics ad
  features (Ads personalization, IDFA collection) — keep them off.

## Notes
- Because shared photos are end-to-end encrypted and auto-expire, you still declare
  "Photos – linked – app functionality" (the data does leave the device), but you can
  truthfully state in your privacy policy that the server cannot read them and they
  are deleted automatically.
