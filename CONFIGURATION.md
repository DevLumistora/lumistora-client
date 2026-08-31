# Lumistora — configuration guide (your tasks)

The in-app, username-based, end-to-end-encrypted capsule-sharing feature is **fully
implemented**. This guide lists the configuration *you* perform, in order, with
example inputs. It's console clicks, a couple of Xcode capabilities, one backend
deploy, and a few value edits. Items are 🔴 required for the MVP or 🟡 optional.

Project facts used below:
- **Bundle ID:** `com.lumistora.lumistora`
- **Apple Team ID:** `2USALF9GCQ`
- **GCP project:** `savvy-droplet-476005-d6` · **region:** `europe-west1`

---

## 1. 🔴 Firebase project

1. [Firebase console](https://console.firebase.google.com/) → **Add project** → choose the existing GCP project `savvy-droplet-476005-d6` (shared billing/infra).
2. **Add app → iOS.** Bundle ID exactly: `com.lumistora.lumistora`.
3. Download **`GoogleService-Info.plist`** and drag it into the Xcode target
   `Lumistora` ("Copy items if needed", target membership ✅). Keep it out of
   public repos.
4. Enable these products in the console:
   - **Authentication** → Sign-in method → enable **Phone**, **Anonymous**, and
     (optional) **Apple**.
   - **Firestore Database** → Create (Native mode, region `eur3`/`europe-west`).
   - **Storage** → Get started.
   - **App Check** → register the app with **App Attest**.
   - **Analytics** → enable (links a GA4 property automatically).

## 2. 🔴 Phone Auth needs APNs (so verification isn't stuck on reCAPTCHA)

Firebase phone verification uses a **silent APNs push** to confirm the device, and
falls back to reCAPTCHA only if that fails.

1. **Push Notifications capability:** Xcode → target `Lumistora` → **Signing &
   Capabilities → + Capability → Push Notifications**.
2. **APNs auth key:** [Apple Developer → Keys](https://developer.apple.com/account/resources/authkeys/list) → create a key with **Apple Push Notifications service (APNs)** → download the `.p8`.
3. **Upload it to Firebase:** console → **Project settings → Cloud Messaging → Apple
   app configuration → APNs Authentication Key → Upload** (needs the Key ID + your
   Team ID `2USALF9GCQ`).

> The app already forwards the APNs token + silent pushes to `FirebaseAuth` (see the
> `AppDelegate` in `LumistoraApp.swift`), so no extra code is needed.

## 3. 🔴 reCAPTCHA fallback URL scheme (Info tab)

Add a URL Type so the reCAPTCHA fallback can return to the app:
1. Xcode → target → **Info → URL Types → +**.
2. Set **URL Schemes** to your **`REVERSED_CLIENT_ID`** (copy it from
   `GoogleService-Info.plist`). Leave identifier/role at defaults.

The app already routes `onOpenURL` through `Auth.auth().canHandle(_:)`.

## 4. 🔴 Test phone numbers (simulator + App Store review)

Firebase console → **Authentication → Sign-in method → Phone → Phone numbers for
testing** → add e.g. `+1 650-555-1234` → code `123456`. Add a second number so you
can send a capsule between two accounts. Put these in your **Review Notes**.

## 5. 🟡 Sign in with Apple (optional account link)

Kept as an optional recovery link. To enable it:
1. Xcode → target → **Signing & Capabilities → + Capability → Sign in with Apple**
   (the entitlement is already in `Lumistora.entitlements`).
2. [Apple Developer → Identifiers](https://developer.apple.com/account/resources/identifiers/list) → `com.lumistora.lumistora` → enable **Sign In with Apple** → Save.

## 6. 🔴 Link the remaining Firebase products (Xcode)

`FirebaseAuth`, `FirebaseCore`, `FirebaseFirestore` are already linked. Add from the
`firebase-ios-sdk` package (target → **General → Frameworks, Libraries, and Embedded
Content → +**):
- `FirebaseStorage`
- `FirebaseAnalytics`
- `FirebaseAppCheck`

## 7. 🔴 App Check tokens

- **Production** uses App Attest automatically (registered in step 1).
- **Debug/Simulator:** run once; the Xcode console prints `App Check debug token:
  'XXXX-…'`. Add it in Firebase console → **App Check → Apps → Manage debug tokens**.
- After testing, set App Check **enforcement** ON for Storage.

## 8. 🔴 Deploy the backend (already written)

```bash
cd backend/capsule-service && ./deploy.sh          # creates the ticket secret, deploys Cloud Run
cd ../firebase && firebase deploy --only firestore:rules,storage,firestore:indexes
```
Then set Firestore TTL + Storage lifecycle as in
[`backend/firebase/README.md`](backend/firebase/README.md). The deploy script prints
the service URL, e.g. `https://capsule-service-abc123-ew.a.run.app`.

The rules now also publish a **public username directory** (`usernames/{handle}`,
`get`-only, server-write-only) — deploy them so lookups work.

## 9. 🔴 Point the app at your service (Config.plist)

```bash
cp "Lumistora/Config.plist.example" "Lumistora/Config.plist"
```
Set `CapsuleServiceURL` to your step-8 Service URL (no trailing slash). `Config.plist`
is gitignored. (There is no longer a `ShareLinkHost` — sharing is fully in-app.)

## 10. 🔴 Host the legal documents

Apple requires a reachable **Privacy Policy** and a **EULA/Terms** for UGC apps. Host
your own and update the URLs in
[`Lumistora/Compliance/Legal.swift`](snap%20capsule/Compliance/Legal.swift), or use
Apple's standard EULA. Templates: [`docs/AppStore/EULA-and-Privacy.md`](docs/AppStore/EULA-and-Privacy.md).
The privacy policy **must disclose the phone number** you now collect.

## 11. 🔴 App Store Connect

- Fill the **privacy nutrition labels** using
  [`docs/AppStore/PrivacyNutritionLabels.md`](docs/AppStore/PrivacyNutritionLabels.md)
  — now including **Phone Number** (linked, app functionality).
- Confirm **account deletion** is reachable: Settings → Account → Delete account.
- Paste [`docs/AppStore/ReviewNotes.md`](docs/AppStore/ReviewNotes.md) into "Notes for
  Review," including your **test phone number + code** from step 4.

---

### Quick verification checklist before submitting

- [ ] App launches, lands in the app (anonymous), capsules work offline.
- [ ] Sharing a capsule prompts phone verification + username, then asks for a
      recipient @username.
- [ ] Sending to a valid @username puts the capsule in that user's **Inbox**; Accept
      imports it and items are shoppable.
- [ ] Report, Block, and Decline all work from the Inbox (blocked senders can't
      deliver).
- [ ] Settings → Account → Delete account removes the account, username, and local data.
- [ ] App Check enforced; backend rejects calls without a valid token.
- [ ] Privacy labels (incl. Phone Number) + privacy policy URL set in App Store Connect.
