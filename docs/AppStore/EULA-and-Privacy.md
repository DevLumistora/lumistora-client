# EULA & Privacy Policy — pointers and starter content

You must host a reachable Privacy Policy and a EULA/Terms. Update the URLs in
`Lumistora/Compliance/Legal.swift`. Below is starter content to adapt with your
counsel — it is not legal advice.

## Option A — use Apple's standard EULA
If you don't want a custom EULA, you may rely on Apple's standard license:
https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
Still host your own **Privacy Policy** (always required).

## Option B — custom EULA (starter outline)
- **Acceptable use:** no objectionable, illegal, infringing, or harmful content;
  share only photos you have the right to share.
- **Zero tolerance** for objectionable content and abusive users; violators are
  removed. (Required wording for Guideline 1.2.)
- **User responsibilities:** you are responsible for content you share.
- **Reporting & enforcement:** in-app reporting; we act within 24 hours; we may
  remove content and terminate accounts.
- **Disclaimers / limitation of liability / governing law.**

## Privacy Policy — must cover
- **What we collect:** a **phone number** (verified by SMS to create your account and
  let others reach you by @username), your chosen **username**, a Firebase user ID,
  optional Apple relay email/name (only if you link Apple), minimal first-party usage
  analytics (Firebase Analytics), and shared capsules (end-to-end encrypted,
  auto-expiring).
- **What we do NOT collect:** location; your contacts/address book; we do not sell
  data; no third-party ad tracking.
- **On-device by default:** photos and metadata stay on the device; only capsules you
  explicitly send leave it, end-to-end encrypted to the recipient such that our servers
  cannot read them.
- **Retention:** shared capsule blobs auto-delete after their TTL (accepted/declined
  shares purge within ~1 hour; unaccepted shares within ~14 days); account deletion
  removes your account, username, active shares, and local data.
- **Your rights:** in-app account deletion; how to contact support.
- **Children:** state your minimum age and compliance posture.
- **Contact:** support email and entity details.

Host both documents at stable HTTPS URLs (e.g. `https://lumistora.app/privacy`,
`https://lumistora.app/terms`) and reference them in App Store Connect.
