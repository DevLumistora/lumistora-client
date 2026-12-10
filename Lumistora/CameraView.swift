import SwiftUI
import AVFoundation
import FirebaseCrashlytics

class CameraViewModel: NSObject, ObservableObject {
    #if targetEnvironment(simulator)
        private let isSimulator = true
    #else
        private let isSimulator = false
        private let deviceControlQueue = DispatchQueue(label: "camera.device.control", qos: .userInteractive)
    #endif
    private let sessionQueue = DispatchQueue(label: "com.lumistora.camera.session", qos: .userInitiated)

    @Published var session = AVCaptureSession()
    @Published var isTaken = false
    @Published private(set) var isCapturing = false
    @Published var alert = false
    @Published var output = AVCapturePhotoOutput()
    @Published var capturedImage: UIImage?
    @Published var permissionGranted = false
    @Published var isSessionReady = false
    @Published var cameraPosition: AVCaptureDevice.Position = .back
    @Published private(set) var flashMode: AVCaptureDevice.FlashMode = .auto
    @Published private(set) var videoZoomFactor: CGFloat = 1
    @Published private(set) var isTorchActive = false
    @Published private(set) var hasRearFlashCapability = false
    @Published private(set) var hasRearTorchCapability = false
    @Published var runtimeErrorMessage: String?
    private var isConfiguring = false
    private var isConfigured = false
    private var wantsSessionRunning = false
    private var currentInput: AVCaptureDeviceInput?
    private var sessionObservers: [NSObjectProtocol] = []

    /// Active video device — used for pinch zoom, focus, flash, and torch.
    private(set) var captureDevice: AVCaptureDevice?

    // Placeholder images for simulator
    private let placeholderImages = [
        UIImage(named: "sample_photo_1"),
        UIImage(named: "sample_photo_2"),
        UIImage(named: "sample_photo_3")
    ].compactMap { $0 } // Remove any nil images

    private var defaultPlaceholderImage: UIImage {
        UIImage(systemName: "photo.fill")?.withTintColor(.white, renderingMode: .alwaysOriginal) ??
        UIImage()
    }

    @Published var imageMetadata: [String: Any] = [:]

    override init() {
        super.init()
        installSessionObservers()
        if !isSimulator {
            checkPermissions()
        } else {
            // In simulator, grant permission by default and setup mock data
            permissionGranted = true
            isSessionReady = true
        }
    }

    deinit {
        sessionObservers.forEach(NotificationCenter.default.removeObserver)
        if !isSimulator {
            let captureSession = session
            sessionQueue.async {
                if captureSession.isRunning { captureSession.stopRunning() }
            }
        }
    }

    func checkPermissions() {
        if isSimulator {
            permissionGranted = true
            isSessionReady = true
            return
        }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            permissionGranted = true
            setupCamera()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] status in
                DispatchQueue.main.async {
                    self?.permissionGranted = status
                    if status {
                        self?.setupCamera()
                    } else {
                        self?.alert = true
                    }
                }
            }
        case .denied, .restricted:
            permissionGranted = false
            alert = true
        @unknown default:
            permissionGranted = false
            alert = true
        }
    }

    func setupCamera() {
        guard !isSimulator else { return }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            wantsSessionRunning = true
            performCameraSetup()
        }
    }

    private func performCameraSetup() {
        guard !isConfiguring else { return }
        isConfiguring = true
        defer { isConfiguring = false }
        let requestedPosition = cameraPosition

        do {
            // All session mutations run on this one serial queue. AVFoundation
            // throws an Objective-C exception if start/stop overlaps a config.
            if session.isRunning { session.stopRunning() }
            session.beginConfiguration()
            do {
                session.sessionPreset = .photo

                // Remove existing input if any
                if let existingInput = currentInput {
                    session.removeInput(existingInput)
                    currentInput = nil
                }

                // Try to get the camera device with retry and discovery logic
                var device: AVCaptureDevice?
                // First attempt: simple default wide-angle camera
                device = AVCaptureDevice.default(.builtInWideAngleCamera,
                                                for: .video,
                                                position: requestedPosition)

                // If still nil, use a discovery session to find any suitable camera
                if device == nil {
                    let discoverySession = AVCaptureDevice.DiscoverySession(
                        deviceTypes: [
                            .builtInWideAngleCamera,
                            .builtInDualCamera,
                            .builtInTripleCamera,
                            .builtInDualWideCamera,
                            .builtInTrueDepthCamera
                        ],
                        mediaType: .video,
                        position: requestedPosition
                    )
                    device = discoverySession.devices.first
                }

                guard let captureDevice = device else {
                    throw NSError(
                        domain: "CameraViewModel",
                        code: -29,
                        userInfo: [NSLocalizedDescriptionKey: "The requested camera is not available."]
                    )
                }

                DispatchQueue.main.async {
                    self.captureDevice = captureDevice
                    self.videoZoomFactor = captureDevice.videoZoomFactor
                    self.isTorchActive = false
                    let rear = captureDevice.position == .back
                    self.hasRearFlashCapability = rear && captureDevice.hasFlash
                    self.hasRearTorchCapability = rear && captureDevice.hasTorch
                    if !rear || !captureDevice.hasFlash {
                        self.flashMode = .off
                    } else if self.flashMode == .off {
                        self.flashMode = .auto
                    }
                }

                let input = try AVCaptureDeviceInput(device: captureDevice)

                if session.canAddInput(input) {
                    session.addInput(input)
                    currentInput = input
                } else {
                    throw NSError(
                        domain: "CameraViewModel",
                        code: -30,
                        userInfo: [NSLocalizedDescriptionKey: "The selected camera input could not be attached."]
                    )
                }

                if !session.outputs.contains(output) {
                    if session.canAddOutput(output) {
                        session.addOutput(output)
                    } else {
                        throw NSError(
                            domain: "CameraViewModel",
                            code: -31,
                            userInfo: [NSLocalizedDescriptionKey: "The photo output could not be attached."]
                        )
                    }
                }
            } catch {
                // A begun configuration must always be balanced, including device
                // discovery/input failures, before any recovery is attempted.
                session.commitConfiguration()
                throw error
            }
            session.commitConfiguration()

            isConfigured = true
            DispatchQueue.main.async {
                self.isSessionReady = true
                self.runtimeErrorMessage = nil
            }
            // `startRunning` must happen after commitConfiguration. Calling it
            // between begin/commit raises an Objective-C exception and terminates
            // the process instead of producing a catchable Swift error.
            if wantsSessionRunning && !session.isRunning {
                session.startRunning()
            }
            AppLog.debug("Camera setup successful", .camera)
        } catch {
            AppLog.error("Camera setup error: \(error.localizedDescription)", .camera)
            isConfigured = false
            DispatchQueue.main.async {
                self.isSessionReady = false
                self.runtimeErrorMessage = "Capture couldn't start: \(error.localizedDescription)"
            }
        }
    }

    private func installSessionObservers() {
        guard !isSimulator else { return }
        let center = NotificationCenter.default
        sessionObservers.append(center.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification,
            object: session,
            queue: nil
        ) { [weak self] note in
            self?.handleRuntimeError(note)
        })
        sessionObservers.append(center.addObserver(
            forName: AVCaptureSession.interruptionEndedNotification,
            object: session,
            queue: nil
        ) { [weak self] _ in
            self?.resumeAfterInterruption()
        })
    }

    private func handleRuntimeError(_ notification: Notification) {
        let error = notification.userInfo?[AVCaptureSessionErrorKey] as? AVError
        if let error { Crashlytics.crashlytics().record(error: error) }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if error?.code == .mediaServicesWereReset {
                isConfigured = false
                performCameraSetup()
            } else {
                DispatchQueue.main.async {
                    self.runtimeErrorMessage = error?.localizedDescription
                        ?? "The camera session stopped unexpectedly. Please try again."
                }
            }
        }
    }

    private func resumeAfterInterruption() {
        sessionQueue.async { [weak self] in
            guard let self, wantsSessionRunning, isConfigured,
                  !isConfiguring, !session.isRunning else { return }
            session.startRunning()
        }
    }

    #if !targetEnvironment(simulator)
    func currentDeviceZoomFactor() -> CGFloat {
        captureDevice?.videoZoomFactor ?? 1
    }

    func setVideoZoomFromPinch(desiredZoom: CGFloat) {
        guard let device = captureDevice else { return }
        let minZ = device.minAvailableVideoZoomFactor
        let maxZ = max(minZ, device.maxAvailableVideoZoomFactor)
        let practicalMax = min(maxZ, CGFloat(14))
        let clamped = min(max(desiredZoom, minZ), practicalMax)
        deviceControlQueue.async {
            guard device.isConnected else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                device.videoZoomFactor = clamped
            } catch { }
            DispatchQueue.main.async { self.videoZoomFactor = clamped }
        }
    }

    func focusAtCapturedPoint(ofInterest normalized: CGPoint, hostView: UIView, reticleCenterInHost: CGPoint) {
        guard let device = captureDevice else { return }
        deviceControlQueue.async {
            guard device.isConnected else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                let sx = min(max(normalized.x, 0), 1)
                let sy = min(max(normalized.y, 0), 1)
                let safe = CGPoint(x: sx, y: sy)
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = safe
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = safe
                    device.exposureMode = .continuousAutoExposure
                }
            } catch { }
        }

        DispatchQueue.main.async {
            CameraPreviewFocusReticle.present(at: reticleCenterInHost, in: hostView)
        }
    }

    func cycleFlashMode() {
        guard let device = captureDevice, device.position == .back, device.hasFlash else { return }
        let modes: [AVCaptureDevice.FlashMode] = [.off, .auto, .on]
        let next: AVCaptureDevice.FlashMode
        if let idx = modes.firstIndex(of: flashMode) {
            next = modes[(idx + 1) % modes.count]
        } else {
            next = modes[0]
        }
        DispatchQueue.main.async { self.flashMode = next }
    }

    func toggleTorch() {
        guard let device = captureDevice, cameraPosition == .back, device.hasTorch else {
            DispatchQueue.main.async { self.isTorchActive = false }
            return
        }
        let turnOn = !isTorchActive
        deviceControlQueue.async {
            guard device.isConnected else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                if turnOn && device.isTorchAvailable && device.isTorchModeSupported(.on) {
                    let level = AVCaptureDevice.maxAvailableTorchLevel
                    try device.setTorchModeOn(level: min(1.0, level))
                } else {
                    device.torchMode = .off
                }
                let nowOn = device.torchMode == .on
                DispatchQueue.main.async { self.isTorchActive = nowOn }
            } catch {
                DispatchQueue.main.async { self.isTorchActive = false }
            }
        }
    }
    #else
    func setVideoZoomFromPinch(desiredZoom: CGFloat) {}
    func currentDeviceZoomFactor() -> CGFloat { 1 }
    func cycleFlashMode() {}
    func toggleTorch() {}
    func focusAtCapturedPoint(ofInterest _: CGPoint, hostView _: UIView, reticleCenterInHost _: CGPoint) {}
    #endif

    func switchCamera() {
        guard !isTaken else { return }
        cameraPosition = cameraPosition == .back ? .front : .back
        let cameraName = cameraPosition == .back ? "BACK" : "FRONT"
        AppLog.debug("Switching to \(cameraName) camera...", .camera)

        sessionQueue.async { [weak self] in
            guard let self, !isConfiguring else { return }
            DispatchQueue.main.async { self.isTorchActive = false }
            isConfigured = false
            performCameraSetup()
        }
    }

    func startSession() {
        guard !isSimulator else { return }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            wantsSessionRunning = true
            if !isConfigured {
                performCameraSetup()
            } else if !isConfiguring && !session.isRunning {
                session.startRunning()
            }
        }
    }

    func stopSession() {
        guard !isSimulator else { return }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            wantsSessionRunning = false
            guard !isConfiguring else { return }
            if session.isRunning { session.stopRunning() }
        }
    }

    func takePicture() {
        guard !isCapturing, !isTaken else { return }
        isCapturing = true
        if isSimulator {
            // In simulator, use either a placeholder image from assets or generate one
            DispatchQueue.main.async {
                if !self.placeholderImages.isEmpty {
                    self.capturedImage = self.placeholderImages.randomElement()
                } else {
                    // Create a test image with timestamp
                    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 600))
                    let testImage = renderer.image { context in
                        // Fill background
                        UIColor.black.setFill()
                        context.fill(CGRect(x: 0, y: 0, width: 800, height: 600))

                        // Add timestamp (no location)
                        let timestamp = Date().formatted(date: .complete, time: .complete)
                        let text = "Test Photo\n\(timestamp)"

                        let attributes: [NSAttributedString.Key: Any] = [
                            .foregroundColor: UIColor.white,
                            .font: UIFont.systemFont(ofSize: 24)
                        ]

                        text.draw(with: CGRect(x: 50, y: 250, width: 700, height: 200),
                                options: .usesLineFragmentOrigin,
                                attributes: attributes,
                                context: nil)
                    }
                    self.capturedImage = testImage
                }
                withAnimation { self.isTaken = true }
                self.isCapturing = false
            }
            return
        }

        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard session.isRunning, isConfigured, !isConfiguring else {
                DispatchQueue.main.async { self.isCapturing = false }
                return
            }

            let settings = AVCapturePhotoSettings()
            #if !targetEnvironment(simulator)
            if let d = captureDevice, d.position == .back, d.hasFlash {
                let mode = flashMode
                settings.flashMode = mode
            }
            #endif

            output.capturePhoto(with: settings, delegate: self)
        }
    }

    func retake() {
        if isSimulator {
            DispatchQueue.main.async {
                withAnimation {
                    self.isTaken = false
                    self.capturedImage = nil
                }
            }
            return
        }

        guard isSessionReady && !isConfiguring else { return }

        DispatchQueue.main.async {
            withAnimation {
                self.isTaken = false
                self.capturedImage = nil
            }
        }

        startSession()
    }

    func savePicture(to album: AlbumEntity, completion: @escaping (Bool, String?) -> Void) {
        guard let image = capturedImage else {
            completion(false, "The captured photo is no longer available. Please retake it.")
            return
        }

        if !isSimulator {
            stopSession()
        }

        Task { @MainActor in
            do {
                try await LiveStoryLightService.shared.save(image, to: album, source: .camera)
                completion(true, nil)
            } catch {
                completion(false, error.localizedDescription)
            }
        }
    }
}

private func flashModeSystemImage(for mode: AVCaptureDevice.FlashMode) -> String {
    switch mode {
    case .off: return "bolt.slash.fill"
    case .auto: return "bolt.badge.automatic.fill"
    case .on: return "bolt.fill"
    @unknown default: return "bolt.slash.fill"
    }
}

private func flashAccessibilityLabel(for mode: AVCaptureDevice.FlashMode) -> String {
    switch mode {
    case .off: return "Photo flash off, tap to change"
    case .auto: return "Photo flash automatic, tap to change"
    case .on: return "Photo flash on, tap to change"
    @unknown default: return "Photo flash, tap to change"
    }
}

extension CameraViewModel: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let imageData = photo.fileDataRepresentation(),
              let raw = UIImage(data: imageData) else {
            DispatchQueue.main.async {
                self.isCapturing = false
                self.runtimeErrorMessage = error?.localizedDescription
                    ?? "The photo could not be captured. Please try again."
            }
            return
        }

        DispatchQueue.main.async {
            self.isCapturing = false
            // Keep the original with its EXIF orientation for preview. The
            // storage encoder applies orientation while downscaling, avoiding
            // a full-resolution bitmap allocation on newer cameras.
            self.capturedImage = raw
            withAnimation { self.isTaken = true }
            self.stopSession()
        }
    }
}

struct CameraView: View {
    @StateObject var camera = CameraViewModel()
    @Environment(\.presentationMode) var presentationMode
    @Environment(\.scenePhase) private var scenePhase

    /// Optional callback invoked after a photo is successfully saved,
    /// allowing the presenting view to update its state (e.g. switch tabs).
    var onCaptureCompleted: (() -> Void)? = nil
    @State private var isSavingPhoto = false
    @State private var saveError: String?
    @State private var selectedAlbumID: UUID?
    @State private var destinations: [AlbumEntity] = []
    @AppStorage("preferredCameraStoryLightID") private var preferredAlbumID = ""

    private var selectedAlbum: AlbumEntity? {
        destinations.first { $0.id == selectedAlbumID }
    }

    private func refreshDestinations() {
        guard let user = UserManager.shared.getCurrentUser() else { destinations = []; selectedAlbumID = nil; return }
        destinations = AlbumManager.shared.getAlbums(for: user).filter {
            !$0.isExternalStoryLight || $0.sourceAlbumId != nil
        }
        if let selectedAlbum, AlbumManager.shared.canAddImage(to: selectedAlbum) { return }
        if let preferred = destinations.first(where: { $0.id?.uuidString == preferredAlbumID }),
           AlbumManager.shared.canAddImage(to: preferred) {
            selectedAlbumID = preferred.id
            return
        }
        selectedAlbumID = AlbumManager.shared.resolveTargetAlbum(for: user)?.id
    }

    var body: some View {
        ZStack {
            Color.black.edgesIgnoringSafeArea(.all)

            if camera.permissionGranted {
                // Show camera preview
                CameraPreview(camera: camera)
                    .edgesIgnoringSafeArea(.all)

                VStack {
                    if !camera.isTaken {
                        Menu {
                            ForEach(destinations, id: \.objectID) { album in
                                Button {
                                    selectedAlbumID = album.id
                                    preferredAlbumID = album.id?.uuidString ?? ""
                                } label: {
                                    Label("\(album.name ?? "Story Light") · \(AlbumManager.shared.getImageCount(for: album))/\(album.maxImages)",
                                          systemImage: selectedAlbumID == album.id ? "checkmark.circle.fill" : "circle")
                                }
                                .disabled(!AlbumManager.shared.canAddImage(to: album))
                            }
                        } label: {
                            Label("Save to \(selectedAlbum?.name ?? "Choose Story Light")", systemImage: "folder")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        .accessibilityHint("Choose where the next camera photo will be saved")
                        .padding(.top, 10)
                        if selectedAlbum == nil {
                            Text("No Story Light has space right now. Free space before taking a photo.")
                                .font(.caption)
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                        }
                    }
                    HStack {
                        // Camera switch button (only show when not taken)
                        if !camera.isTaken {
                            Button(action: camera.switchCamera) {
                                Image(systemName: "camera.rotate")
                                    .foregroundColor(.white)
                                    .font(.system(size: 18))
                                    .padding(14)
                                    .background(
                                        ZStack {
                                            Circle()
                                                .fill(.ultraThinMaterial)

                                            Circle()
                                                .fill(
                                                    LinearGradient(
                                                        gradient: Gradient(colors: [
                                                            Color.white.opacity(0.3),
                                                            Color.white.opacity(0.1)
                                                        ]),
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                )
                                        }
                                    )
                                    .overlay(
                                        Circle()
                                            .stroke(
                                                LinearGradient(
                                                    gradient: Gradient(colors: [
                                                        Color.white.opacity(0.5),
                                                        Color.white.opacity(0.2)
                                                    ]),
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                ),
                                                lineWidth: 1
                                            )
                                    )
                                    .shadow(color: Color.black.opacity(0.3), radius: 10, y: 5)
                            }
                            .padding(.top, 50)
                            .padding(.leading)

                            #if !targetEnvironment(simulator)
                            if !camera.isTaken && camera.cameraPosition == .back {
                                if camera.hasRearFlashCapability {
                                    Button(action: { camera.cycleFlashMode() }) {
                                        Image(systemName: flashModeSystemImage(for: camera.flashMode))
                                            .foregroundColor(.white)
                                            .font(.system(size: 18))
                                            .padding(14)
                                            .background(
                                                Circle()
                                                    .fill(.ultraThinMaterial)
                                            )
                                            .overlay(
                                                Circle()
                                                    .stroke(Color.white.opacity(0.25), lineWidth: 1)
                                            )
                                            .shadow(color: Color.black.opacity(0.3), radius: 10, y: 5)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(flashAccessibilityLabel(for: camera.flashMode))
                                    .padding(.top, 50)
                                } else if camera.hasRearTorchCapability {
                                    Button(action: { camera.toggleTorch() }) {
                                        Image(systemName: camera.isTorchActive ? "flashlight.on.fill" : "flashlight.off.fill")
                                            .foregroundStyle(camera.isTorchActive ? Color.yellow : Color.white)
                                            .font(.system(size: 18))
                                            .padding(14)
                                            .background(
                                                Circle()
                                                    .fill(.ultraThinMaterial)
                                            )
                                            .overlay(
                                                Circle()
                                                    .stroke(Color.white.opacity(0.25), lineWidth: 1)
                                            )
                                            .shadow(color: Color.black.opacity(0.3), radius: 10, y: 5)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(camera.isTorchActive ? "Turn flashlight off" : "Turn flashlight on")
                                    .padding(.top, 50)
                                }
                            }
                            #endif
                        } else {
                            Spacer()
                        }

                        Spacer()

                        Button(action: { presentationMode.wrappedValue.dismiss() }) {
                            Image(systemName: "xmark")
                                .foregroundColor(.white)
                                .font(.system(size: 18))
                                .padding(14)
                                .background(
                                    ZStack {
                                        Circle()
                                            .fill(.ultraThinMaterial)

                                        Circle()
                                            .fill(
                                                LinearGradient(
                                                    gradient: Gradient(colors: [
                                                        Color.white.opacity(0.3),
                                                        Color.white.opacity(0.1)
                                                    ]),
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                            )
                                    }
                                )
                                .overlay(
                                    Circle()
                                        .stroke(
                                            LinearGradient(
                                                gradient: Gradient(colors: [
                                                    Color.white.opacity(0.5),
                                                    Color.white.opacity(0.2)
                                                ]),
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            ),
                                            lineWidth: 1
                                        )
                                )
                                .shadow(color: Color.black.opacity(0.3), radius: 10, y: 5)
                        }
                        .padding(.top, 50)
                        .padding(.trailing)
                    }

                    Spacer()

                    HStack {
                        if camera.isTaken {
                                Button(action: camera.retake) {
                                    Image(systemName: "arrow.counterclockwise")
                                        .foregroundColor(.white)
                                        .font(.system(size: 24))
                                        .padding(16)
                                        .background(
                                            ZStack {
                                                Circle()
                                                    .fill(.ultraThinMaterial)

                                                Circle()
                                                    .fill(
                                                        LinearGradient(
                                                            gradient: Gradient(colors: [
                                                                Color.white.opacity(0.3),
                                                                Color.white.opacity(0.1)
                                                            ]),
                                                            startPoint: .topLeading,
                                                            endPoint: .bottomTrailing
                                                        )
                                                    )
                                            }
                                        )
                                        .overlay(
                                            Circle()
                                                .stroke(
                                                    LinearGradient(
                                                        gradient: Gradient(colors: [
                                                            Color.white.opacity(0.5),
                                                            Color.white.opacity(0.2)
                                                        ]),
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    ),
                                                    lineWidth: 1
                                                )
                                        )
                                        .shadow(color: Color.black.opacity(0.3), radius: 10, y: 5)
                                }
                                .padding(.horizontal)
                                .accessibilityLabel("Retake photo")

                                Button(action: {
                                    guard !isSavingPhoto else { return }
                                    isSavingPhoto = true
                                    guard let destination = selectedAlbum else {
                                        saveError = "Choose a Story Light with space for this photo."
                                        isSavingPhoto = false
                                        return
                                    }
                                    camera.savePicture(to: destination) { success, error in
                                        DispatchQueue.main.async {
                                            isSavingPhoto = false
                                            if success {
                                                onCaptureCompleted?()
                                                presentationMode.wrappedValue.dismiss()
                                            } else {
                                                saveError = error ?? "The photo could not be saved. Please try again."
                                            }
                                        }
                                    }
                                }) {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(.white)
                                        .font(.system(size: 24))
                                        .padding(16)
                                        .background(
                                            ZStack {
                                                Circle()
                                                    .fill(
                                                        LinearGradient(
                                                            gradient: Gradient(colors: [
                                                                Color.green,
                                                                Color.green.opacity(0.8)
                                                            ]),
                                                            startPoint: .topLeading,
                                                            endPoint: .bottomTrailing
                                                        )
                                                    )

                                                Circle()
                                                    .fill(
                                                        LinearGradient(
                                                            gradient: Gradient(colors: [
                                                                Color.white.opacity(0.3),
                                                                Color.white.opacity(0.0)
                                                            ]),
                                                            startPoint: .top,
                                                            endPoint: .bottom
                                                        )
                                                    )
                                            }
                                        )
                                        .overlay(
                                            Circle()
                                                .stroke(
                                                    LinearGradient(
                                                        gradient: Gradient(colors: [
                                                            Color.white.opacity(0.5),
                                                            Color.white.opacity(0.2)
                                                        ]),
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    ),
                                                    lineWidth: 1
                                                )
                                        )
                                        .shadow(color: Color.green.opacity(0.4), radius: 12, y: 6)
                                }
                                .padding(.horizontal)
                                .disabled(isSavingPhoto)
                                .accessibilityLabel("Save photo")
                            } else {
                                Button(action: camera.takePicture) {
                                    ZStack {
                                        Circle()
                                            .fill(
                                                LinearGradient(
                                                    gradient: Gradient(colors: [
                                                        Color.white,
                                                        Color.white.opacity(0.9)
                                                    ]),
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                            )
                                            .frame(width: 70, height: 70)

                                        Circle()
                                            .stroke(
                                                LinearGradient(
                                                    gradient: Gradient(colors: [
                                                        Color.white.opacity(0.8),
                                                        Color.white.opacity(0.4)
                                                    ]),
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                ),
                                                lineWidth: 4
                                            )
                                            .frame(width: 76, height: 76)

                                        Image(systemName: "camera.fill")
                                            .foregroundColor(.black)
                                            .font(.system(size: 28))
                                    }
                                    .shadow(color: Color.black.opacity(0.4), radius: 20, y: 10)
                                }
                                .disabled(selectedAlbum == nil || camera.isCapturing)
                                .accessibilityLabel("Take photo")
                        }
                    }
                    .padding(.bottom, 40)
                }
            } else {
                VStack {
                    Text("Camera Access Required")
                        .font(.title2)
                        .foregroundColor(.white)
                        .padding()
                    Text("Please enable camera access in Settings to use this feature.")
                        .multilineTextAlignment(.center)
                        .foregroundColor(.white)
                        .padding()
                    Button("Open Settings") {
                        if let settingsUrl = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(settingsUrl)
                        }
                    }
                    .padding()
                }
            }
        }
        .overlay {
            if isSavingPhoto {
                StoryLightLoadingOverlay(
                    title: "Saving Photo",
                    subtitle: "Adding it safely to your Story Light"
                )
            }
        }
        .alert("Couldn’t Save Photo", isPresented: Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )) {
            Button("OK", role: .cancel) { saveError = nil }
        } message: {
            Text(saveError ?? "Please try again.")
        }
        .edgesIgnoringSafeArea(.all)
        .onAppear {
            // Creating missing folders posts a repository notification. Do it
            // once here, never from the notification-driven refresh below.
            UserManager.shared.ensureDefaultAlbumsForCurrentUser()
            refreshDestinations()
        }
        .onReceive(NotificationCenter.default.publisher(for: .storyLightRepositoryDidChange)) { _ in
            refreshDestinations()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                camera.startSession()
            case .inactive, .background:
                camera.stopSession()
            @unknown default:
                camera.stopSession()
            }
        }
        .onDisappear { camera.stopSession() }
        .alert("Camera Unavailable", isPresented: Binding(
            get: { camera.runtimeErrorMessage != nil },
            set: { if !$0 { camera.runtimeErrorMessage = nil } }
        )) {
            Button("Close Capture", role: .cancel) {
                camera.runtimeErrorMessage = nil
                presentationMode.wrappedValue.dismiss()
            }
            Button("Try Again") {
                camera.runtimeErrorMessage = nil
                camera.setupCamera()
            }
        } message: {
            Text(camera.runtimeErrorMessage ?? "Please try again.")
        }
        .alert(isPresented: $camera.alert) {
            Alert(
                title: Text("Camera Access Required"),
                message: Text("Please enable camera access in Settings to use this feature."),
                primaryButton: .default(Text("Open Settings")) {
                    if let settingsUrl = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(settingsUrl)
                    }
                },
                secondaryButton: .cancel(Text("Cancel")) {
                    presentationMode.wrappedValue.dismiss()
                }
            )
        }
    }
}

struct CameraPreview: UIViewRepresentable {
    @ObservedObject var camera: CameraViewModel

    #if targetEnvironment(simulator)
    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: UIScreen.main.bounds)
        view.backgroundColor = .black

        // Add a label to indicate simulator mode
        let label = UILabel()
        label.text = "📸 Camera Preview (Simulator)"
        label.textColor = .white
        label.textAlignment = .center
        label.frame = CGRect(x: 0, y: view.bounds.height/2 - 50, width: view.bounds.width, height: 100)
        view.addSubview(label)

        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
    #else
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let parent: CameraPreview
        var previewLayer: AVCaptureVideoPreviewLayer?
        private var pinchBaseZoom: CGFloat = 1

        init(parent: CameraPreview) {
            self.parent = parent
        }

        func bind(to view: UIView) {
            if previewLayer == nil {
                let layer = AVCaptureVideoPreviewLayer(session: parent.camera.session)
                layer.videoGravity = .resizeAspectFill
                view.layer.insertSublayer(layer, at: 0)
                previewLayer = layer

                view.isMultipleTouchEnabled = true
                let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
                pinch.delegate = self
                view.addGestureRecognizer(pinch)
                let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
                view.addGestureRecognizer(tap)
            }
            previewLayer?.frame = view.bounds
        }

        @objc private func handlePinch(_ g: UIPinchGestureRecognizer) {
            guard g.view != nil else { return }
            switch g.state {
            case .began:
                pinchBaseZoom = parent.camera.currentDeviceZoomFactor()
            case .changed, .ended, .cancelled:
                parent.camera.setVideoZoomFromPinch(desiredZoom: pinchBaseZoom * g.scale)
            default:
                break
            }
        }

        @objc private func handleTap(_ g: UITapGestureRecognizer) {
            guard g.state == .ended, let view = g.view, let layer = previewLayer else { return }
            let p = g.location(in: view)
            let devicePoint = layer.captureDevicePointConverted(fromLayerPoint: p)
            parent.camera.focusAtCapturedPoint(ofInterest: devicePoint, hostView: view, reticleCenterInHost: p)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        context.coordinator.bind(to: view)
        if camera.isSessionReady {
            camera.startSession()
        }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.bind(to: uiView)
    }
    #endif
}

#if !targetEnvironment(simulator)
private enum CameraPreviewFocusReticle {
    private static let viewTag = 9_876_541

    static func present(at center: CGPoint, in container: UIView) {
        container.subviews.filter { $0.tag == viewTag }.forEach { $0.removeFromSuperview() }
        let side: CGFloat = 72
        let box = UIView(
            frame: CGRect(
                x: center.x - side / 2,
                y: center.y - side / 2,
                width: side,
                height: side
            )
        )
        box.tag = viewTag
        box.layer.borderColor = UIColor.systemYellow.cgColor
        box.layer.borderWidth = 1.5
        box.backgroundColor = .clear
        box.alpha = 1
        box.transform = .identity
        container.addSubview(box)
        UIView.animate(
            withDuration: 0.18,
            delay: 0,
            options: [.curveEaseOut]
        ) {
            box.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
        } completion: { _ in
            UIView.animate(withDuration: 0.45, delay: 0.2, options: [.curveEaseIn]) {
                box.alpha = 0
            } completion: { _ in
                box.removeFromSuperview()
            }
        }
    }
}
#endif
