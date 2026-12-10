# Lumistora

An AI-powered photo management iOS application that uses Google Cloud Vision API and Apple Vision Framework to intelligently analyze, organize, and search through your photo collection.

## Features

- 📸 **Smart Photo Capture**: Take photos with automatic metadata extraction
- 🔍 **AI-Powered Search**: Search your photos using natural language queries
- 🏷️ **Automatic Tagging**: Images are automatically tagged with detected objects, scenes, labels, and brands
- 📦 **Capsule Organization**: Organize photos into capsules (albums) with configurable image limits
- 🎨 **Brand Detection**: Automatically detect brands and products in images
- 🤝 **In-app Capsule Sharing (E2E encrypted)**: Send a capsule directly to another user by their **@username** — encrypted on-device and wrapped to the recipient's key, so the server never sees your photos. It lands in their **inbox** to accept or decline. Nothing leaves the app.
- 🛍️ **Explore Products**: Share a photo to the Google app’s Lens action to view visual product results
- 📱 **Phone-verified identity + @username**: Anonymous by default; a verified phone number and a unique username establish a durable identity when sharing (Sign in with Apple optional for recovery)
- 📊 **Minimal first-party analytics**: Login and key-activity tracking via Firebase (no cross-app tracking, no ATT prompt)
- 💾 **Local-first Storage**: Your photos and metadata stay on device (Core Data); only explicitly shared capsules leave it, encrypted
- 🔐 **Privacy & Safety**: App Check (App Attest), report/block, EULA, in-app account deletion

## Requirements

- iOS 18.4+
- Xcode 16+
- Swift Package Manager (Firebase + Apple packages; no CocoaPods)
- A Firebase project + `GoogleService-Info.plist` (see [CONFIGURATION.md](CONFIGURATION.md))

> **Setting up sharing / accounts / analytics for the first time?**
> Follow **[CONFIGURATION.md](CONFIGURATION.md)** — it lists every console/config
> step (Firebase, Phone Auth + APNs, App Check, backend deploy) with example inputs.

## Installation

### 1. Clone the Repository

```bash
git clone <repository-url>
cd "Lumistora"
```

### 2. Install Dependencies

```bash
pod install
```

### 3. Configure API Access

Photo analysis (Vision) and voice search (Gemini) call **Cloud Run proxies** by default, so **no API keys are required in the iOS app** for normal use. Keys live in Google Secret Manager on the server.

Optional overrides for local development or a custom proxy URL:

#### Option A: Environment Variables (CI/CD or Xcode scheme)

```bash
export GEMINI_PROXY_URL=https://your-gemini-proxy.run.app
export GEMINI_API_KEY=your_gemini_api_key_here   # direct Gemini fallback only
```

Add the same variables under **Product → Scheme → Edit Scheme → Run → Arguments → Environment Variables** when running from Xcode.

#### Option B: .env File (local reference)

```bash
cp .env.example .env
```

The `.env` file is gitignored. Values there are **not** read automatically by the iOS app unless you also set them in Xcode or `Secrets.plist`.

#### Option C: Secrets.plist (direct Gemini fallback for voice search)

```bash
cp "Lumistora/Secrets.plist.example" "Lumistora/Secrets.plist"
```

Set `GeminiAPIKey` only if you want voice search to call Gemini directly instead of the Cloud Run proxy. `Secrets.plist` is gitignored.

#### Option D: Config.plist (custom proxy URL)

```bash
cp "Lumistora/Config.plist.example" "Lumistora/Config.plist"
```

Set `GeminiProxyURL` if your deployed proxy URL differs from the app default. See `backend/gemini-proxy/README.md` for deploy steps.

### 4. Open the Workspace

```bash
open "Lumistora.xcworkspace"
```

**Important**: Always open the `.xcworkspace` file (not `.xcodeproj`) when using CocoaPods.

### 5. Build and Run

1. Select your target device or simulator
2. Press `Cmd + B` to build
3. Press `Cmd + R` to run

## Project Structure

```
Lumistora/
├── Lumistora/              # Main app source code
│   ├── LumistoraApp.swift   # App entry point
│   ├── ContentView.swift      # Main UI view
│   ├── CameraView.swift       # Camera interface
│   ├── CapsuleRepositoryView.swift  # Album management
│   ├── ImageAnalyzer.swift    # Image analysis logic
│   ├── GoogleVisionService.swift    # Google Vision API integration
│   ├── MetadataManager.swift  # Core Data operations
│   ├── UserManager.swift      # User management
│   └── Assets.xcassets/       # App assets
├── LumistoraTests/         # Unit tests
├── LumistoraUITests/       # UI tests
├── Podfile                    # CocoaPods dependencies
└── README.md                  # This file
```

## Dependencies

- **GoogleCloudVision**: Google Cloud Vision API client
- **SwiftyJSON**: JSON parsing library

## Architecture

### Core Components

- **Core Data**: Local-first persistence for users, albums, and images
- **Google Vision API** (via Cloud Run proxy): image analysis for labels, objects, brands
- **Apple Vision Framework**: On-device image analysis
- **SwiftUI**: Modern declarative UI framework
- **Firebase Auth (Phone + optional Apple)**: identity, anonymous-first
- **Firebase App Check (App Attest)**: backend request integrity
- **Capsule Share service** (Cloud Run) + **Firestore** + **Cloud Storage**: the
  zero-knowledge broker for directed, E2E-encrypted capsule transfer + the @username directory
- **Firebase Analytics + Firestore `users/{uid}`**: minimal first-party usage/login tracking

### Source layout (modules)

```
Lumistora/
├── Auth/            # AuthManager (phone + Apple), phone-auth UI, App Check factory
├── Identity/        # CapsuleKeyStore (X25519 keychain), ProfileManager, username setup UI
├── Networking/      # BackendClient (ID token + App Check headers)
├── Sharing/         # crypto + key-wrap, SCAP1 bundle, share service, importer, pick-recipient + inbox UI
├── Analytics/       # AnalyticsService, UserActivityRecorder (Firestore)
└── Compliance/      # moderation (report/block), account deletion, EULA, account UI
```

### Data Model

- **UserEntity**: local user, keyed by `firebaseUID`, plus the chosen `username`
- **AlbumEntity**: a capsule; received capsules carry `origin`, `isReadOnly`,
  `shareId`, `senderId`, `senderUsername`, `senderName`, `receivedAt`
- **ImageEntity**: a photo with metadata and relationships
- **LabelEntity, ColorEntity, ObjectEntity, SceneEntity, BrandEntity, FaceEntity**: metadata tags

### Capsule sharing (directed, end-to-end encrypted)

Photos + metadata are packaged (`SCAP1`) and encrypted on device with a random
AES-256-GCM content key. That content key is **wrapped to the recipient's X25519
public key** (X25519 → HKDF → AES-GCM); the recipient's private key never leaves their
Keychain. Only ciphertext + an opaque wrapped key + a routing row reach the cloud, so
the server is zero-knowledge. The recipient accepts from their in-app inbox. See
[`backend/capsule-service/PROTOCOL.md`](backend/capsule-service/PROTOCOL.md) and
[`backend/capsule-service/README.md`](backend/capsule-service/README.md).

## Security & privacy

- ✅ API keys/secrets never hardcoded; `.env`, `Secrets.plist`, `Config.plist`, `GoogleService-Info.plist` are kept out of source control
- ✅ Phone-verified identity + unique @username (Sign in with Apple optional); no passwords stored
- ✅ Backend calls require Firebase ID token **and** App Check (App Attest)
- ✅ Shared capsules are end-to-end encrypted to the recipient (X25519 key wrap); the device private key stays in the Keychain; server can't read photos; blobs auto-expire
- ✅ Photos and metadata stay on device unless explicitly shared
- ✅ No location collected; first-party analytics only (no ATT prompt)
- ✅ UGC safety: report content, block user, EULA, in-app account deletion (Guidelines 1.2 & 5.1.1(v))

See [CONFIGURATION.md](CONFIGURATION.md) and [`docs/AppStore/`](docs/AppStore/) for the
App Store submission checklist, privacy nutrition labels, and review notes.

## Development

### Running Tests

```bash
# Unit tests
Cmd + U in Xcode

# Or via command line
xcodebuild test -workspace "Lumistora.xcworkspace" -scheme "Lumistora" -destination 'platform=iOS Simulator,name=iPhone 15'
```

### Code Style

- Follow Swift API Design Guidelines
- Use SwiftUI best practices
- Maintain consistent naming conventions
- Add documentation comments for public APIs

## Contributing

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/amazing-feature`)
3. Commit your changes (`git commit -m 'Add some amazing feature'`)
4. Push to the branch (`git push origin feature/amazing-feature`)
5. Open a Pull Request

## License

[Add your license here]

## Support

For issues and questions, please open an issue on GitHub.

## Acknowledgments

- Google Cloud Vision API for image analysis capabilities
- Apple Vision Framework for on-device processing
