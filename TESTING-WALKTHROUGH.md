# Lumistora — configure & test the share feature (detailed walkthrough)

Follow top to bottom. Each phase ends with a **✓ Verify** you should pass before
moving on. Sharing is now **fully in-app**: you verify a phone number, pick a unique
**@username**, and send a capsule directly to another user's username. It arrives in
their **Inbox** to accept or decline. Everything is end-to-end encrypted.

Project facts you'll reuse:
- **Bundle ID:** `com.lumistora.lumistora`
- **Apple Team ID:** `2USALF9GCQ`
- **GCP / Firebase project:** `savvy-droplet-476005-d6`
- **Region:** `europe-west1`

You can test on the **iOS Simulator** using Firebase **test phone numbers** (no real
SMS needed). App Check uses a debug provider in DEBUG builds.

---

## Phase 0 — Install tooling (~15 min)

```bash
brew install node
npm install -g firebase-tools
brew install --cask google-cloud-sdk
```

**✓ Verify**
```bash
node --version        # v20+
firebase --version    # 13+
gcloud --version      # any recent
```

---

## Phase 1 — Firebase project & app registration (~10 min)

1. [Firebase console](https://console.firebase.google.com/) → **Add project** → select
   the existing Google Cloud project `savvy-droplet-476005-d6`.
2. **iOS+** ("Add app") → **Apple bundle ID** `com.lumistora.lumistora` → Register.
3. **Download `GoogleService-Info.plist`** (added to Xcode in Phase 4).

**✓ Verify** Note two keys from the plist: `STORAGE_BUCKET` (e.g.
`savvy-droplet-476005-d6-42b8a.firebasestorage.app`) and `REVERSED_CLIENT_ID`
(starts with `com.googleusercontent.apps.…`). You'll use both later.

---

## Phase 2 — Enable Firebase products (~10 min)

Firebase console left nav:

1. **Authentication → Get started → Sign-in method:**
   - **Phone → Enable.** (Primary login.)
   - **Anonymous → Enable.** (App signs in anonymously on first launch — required.)
   - **Apple → Enable** *(optional; account-recovery link only).*
   - **Phone → Phone numbers for testing →** add two numbers with fixed codes, e.g.
     `+1 650-555-1234 / 123456` and `+1 650-555-5678 / 654321`. These let you send a
     capsule between two accounts on two simulators without real SMS.
2. **Firestore Database → Create database → Production mode →** location `eur3` → Enable.
3. **Storage → Get started → Production mode →** same location → Done. Confirm the
   bucket matches the plist `STORAGE_BUCKET`.
4. **App Check → Get started →** register the iOS app with **App Attest**.

**✓ Verify** Authentication (Phone + Anonymous), Firestore, Storage, and App Check all
show enabled.

---

## Phase 3 — Phone Auth plumbing: APNs + capabilities (~10 min)

Phone verification confirms the device via a **silent APNs push** (reCAPTCHA is the
fallback).

1. **APNs auth key:** [Apple Developer → Keys](https://developer.apple.com/account/resources/authkeys/list)
   → **+** → enable **Apple Push Notifications service (APNs)** → download the `.p8`
   (note the **Key ID**).
2. **Upload to Firebase:** console → **Project settings → Cloud Messaging → Apple app
   configuration → APNs Authentication Key → Upload** (Key ID + Team `2USALF9GCQ`).
3. *(Optional, Apple link)* [Identifiers](https://developer.apple.com/account/resources/identifiers/list)
   → `com.lumistora.lumistora` → enable **Sign In with Apple** → Save.

**✓ Verify** The APNs key shows under Cloud Messaging → Apple app configuration.

---

## Phase 4 — Xcode configuration (~12 min)

Open `Lumistora.xcworkspace`.

1. **Add the config file:** drag `GoogleService-Info.plist` into the `Lumistora`
   group (✅ Copy items, ✅ target `Lumistora`), next to `Assets.xcassets`.
2. **Link the 3 Firebase products** (target → **General → Frameworks, Libraries, and
   Embedded Content → +**, from `firebase-ios-sdk`):
   `FirebaseStorage`, `FirebaseAnalytics`, `FirebaseAppCheck`.
3. **Capabilities** (target → **Signing & Capabilities → + Capability**):
   - **Push Notifications** (required for phone-auth silent push).
   - **Sign in with Apple** *(optional; only if you enabled Apple in Phase 3.3)*.
4. **reCAPTCHA fallback URL scheme** (target → **Info → URL Types → +**): set **URL
   Schemes** to your `REVERSED_CLIENT_ID` from the plist.

**✓ Verify** Build (**⌘B**). It may complain at runtime about a missing backend URL,
but it should **compile**. Send me any compile errors.

---

## Phase 5 — Deploy the backend (~15 min)

```bash
gcloud auth login
gcloud config set project savvy-droplet-476005-d6
firebase login

cd "/Users/raj/Documents/Lumistora/lumistora-client/backend/capsule-service"
./deploy.sh          # auto-creates TICKET_SECRET, grants IAM, deploys Cloud Run

cd ../firebase
firebase use savvy-droplet-476005-d6
firebase deploy --only firestore:rules,storage,firestore:indexes
```

The deploy prints a **Service URL** like `https://capsule-service-xxxx-ew.a.run.app`.
Copy it.

**✓ Verify**
```bash
curl https://capsule-service-xxxx-ew.a.run.app/health   # → {"status":"ok"}
```

> To prove the flow before wiring App Check debug tokens, you may temporarily run:
> ```bash
> gcloud run services update capsule-service --project=savvy-droplet-476005-d6 \
>   --region=europe-west1 --update-env-vars=APP_CHECK_ENFORCE=false
> ```
> Re-enable with `APP_CHECK_ENFORCE=true`. **Do not ship with it off.**

---

## Phase 6 — Point the app at your service (~3 min)

```bash
cd "/Users/raj/Documents/Lumistora/lumistora-client"
cp "Lumistora/Config.plist" "Lumistora/Config.plist" 2>/dev/null || \
  cp "Lumistora/Config.plist.example" "Lumistora/Config.plist"
```
Set `CapsuleServiceURL` to your Phase 5 URL (no trailing slash). There is no
`ShareLinkHost` anymore — sharing is fully in-app.

**✓ Verify** `Config.plist` appears in the Xcode navigator under the app group.

---

## Phase 7 — App Check debug token (~5 min)

(Skip if you set `APP_CHECK_ENFORCE=false` in Phase 5.)

1. Run on a simulator (**⌘R**).
2. Console prints `App Check debug token: 'ABCD1234-…'` — copy the UUID.
3. Firebase console → **App Check → Apps →** your app → **⋮ → Manage debug tokens →
   Add token** → paste → save.

**✓ Verify** Re-run; backend calls no longer fail with `APP_CHECK_FAILED`.

---

## Phase 8 — First run sanity (~3 min)

Run the app. On first launch it signs in **anonymously** (silent). Existing capsules
and camera/import still work offline.

**✓ Verify** No crash on launch; the Capsule Repository shows your capsules.

---

## Phase 9 — Set up identity (phone + username)

1. Open a capsule → toolbar **Share** (or long-press a capsule → **Share**).
2. You're prompted to **Set up sharing** → **Verify your phone**: enter a **test
   number** from Phase 2 (e.g. `+16505551234`) → **Send code** → enter its fixed code
   (`123456`) → **Verify**.
3. **Choose your username** (e.g. `pooja_kk`) — you'll see live availability — →
   **Claim @pooja_kk**.

**✓ Verify** About tab → **Account** shows `@pooja_kk`, your phone number, and your
User ID. In Firebase → Firestore, `usernames/pooja_kk` exists with a `publicKey`, and
`users/{uid}.username` is set.

---

## Phase 10 — Send + receive a capsule

### 10A — Two accounts on two simulators (recommended)
1. **Simulator A** (username `pooja_kk`): open a capsule with a few indexed photos →
   **Share** → enter the **other** account's username → **Find user** → **Send capsule**.
2. **Simulator B**: launch the app → set up identity with the **second** test number →
   pick a username (e.g. `alex_r`). Redo step 1 targeting `@alex_r` from A.
3. On **B**: About → **Inbox** → the capsule from `@pooja_kk` appears → open it →
   **Accept & open** → **Add to my capsules**.
4. Open a downloadable photo → Explore Products → share it to the Google app’s Lens action
   shopping results.
5. Back in the Inbox, also try **Decline**, **Report**, and **Block sender** on a
   second test share.

**✓ This exercises the whole pipeline:** phone auth → username directory → encrypt →
wrap key to recipient → inbox → accept → download → unwrap → decrypt → import →
shoppable.

**✓ Verify in the consoles:**
- Firestore → `usernames/{both handles}` docs with `publicKey`.
- Firestore → `shares/{id}` addressed to the recipient (`recipientUid`,
  `wrappedKey`, `status`).
- Storage → `shares/{senderUid}/{id}.bin` (opaque blob); it disappears shortly after
  accept/decline (retention is shortened on pickup).
- A **Report** creates a doc under Firestore → `reports`.
- After **Block**, sending again from the blocked account is refused.

### 10B — Single simulator smoke test
You can't send to yourself, but you can verify setup + directory: complete Phase 9,
then in **Share** type a **non-existent** username → expect "No Lumistora user with
that username." Type your **own** username → expect "You can't share a capsule with
yourself."

---

## Phase 11 — Account deletion

About → **Account → Delete account** → confirm (you may be asked to re-verify your
phone). This calls the server to revoke your outgoing shares + blobs, release your
username, and delete your profile, then deletes the Firebase account and wipes local
data + the on-device key.

**✓ Verify** `usernames/{yourHandle}` and `users/{uid}` are gone in Firestore; the app
drops back to an anonymous session.

---

## Phase 12 — Troubleshooting

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| Compile errors mentioning Firebase types | Products not linked | Phase 4.2; send me the exact error |
| Phone code never arrives / stuck | APNs key not uploaded, or not a test number | Phase 3.2; or use a Phase 2 test number on simulator |
| `APP_CHECK_FAILED` / 401 on share | Debug token not registered | Phase 7, or `APP_CHECK_ENFORCE=false` |
| `Anonymous sign-in failed: restricted to administrators` | Anonymous provider disabled | Phase 2.1 — enable **Anonymous** |
| "No Lumistora user with that username" | Recipient hasn't set up a username | Recipient completes Phase 9 first |
| "Set up a username before sharing" | Sender skipped username setup | Complete Phase 9 |
| "Encrypted capsule was not uploaded before sharing" | App bucket ≠ server bucket | Make the deploy `STORAGE_BUCKET` match the plist |
| "Could not unlock this capsule…" on accept | Recipient re-installed (new device key) after the share was sent | Old shares encrypted to the previous key can't open; re-send |
| "Unable to share with this user" | Recipient has blocked the sender | Expected |

---

When you finish (or hit a wall on) a phase, tell me what you saw and I'll help before
you continue.
