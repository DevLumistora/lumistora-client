//
//  ContentView.swift
//  Lumistora
//
//  Created by administrator on 25/05/2025.
//

import SwiftUI
 
struct ContentView: View {
    @EnvironmentObject var networkMonitor: NetworkMonitor
    @EnvironmentObject private var authManager: AuthManager
    @ObservedObject private var profile = ProfileManager.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var isShowingCamera = false
    @State private var isShowingGalleryImport = false
    @State private var isShowingVoiceSearch = false
    @State private var isShowingInbox = false
    @State private var searchText = ""
    @State private var searchResults: [ImageSearchResult] = []
    @State private var selectedTab = 1
    @State private var showNetworkAlert = false
    @State private var receivedStoryLightToast: ReceivedStoryLightToastModel?
    @State private var toastDismissTask: Task<Void, Never>?
    @State private var isCheckingInbox = false
    @State private var networkAlertMessage: String = "Lumistora needs an internet connection to analyze photos. Please check your connection and try again."
    
    var body: some View {
        NavigationView {
            ZStack {
                // Match overall background to the footer/menu background
                LinearGradient(
                    gradient: Gradient(colors: [
                        Color.black.opacity(0.80),
                        Color.black.opacity(0.90)
                    ]),
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
                
                VStack(spacing: 0) {
                    // Content area
                    ZStack {
                        switch selectedTab {
                        case 0:
                            // Home/Search view
                            VStack(spacing: 0) {
                                SearchBar(text: $searchText, onSearch: performSearch)
                                    .padding(.horizontal)
                                    .padding(.top)
                                
                                ScrollView {
                                    if searchResults.isEmpty {
                                        EmptyStateView()
                                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    } else {
                                        SearchResultsList(results: searchResults)
                                    }
                                }
                            }
                        case 1:
                            // Capsule Repository
                            CapsuleRepositoryView()
                        case 2:
                            // About
                            SettingsView()
                        default:
                            EmptyView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    
                    // Footer Menu with higher contrast
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            FooterMenuItem(icon: "camera.fill", title: "Capture", isSelected: selectedTab == 0) {
                                isShowingCamera = true
                            }

                            FooterMenuItem(icon: "photo.badge.plus", title: "Import", isSelected: false) {
                                isShowingGalleryImport = true
                            }
                            
                            FooterMenuItem(icon: "waveform.circle.fill", title: "Voice", isSelected: false) {
                                isShowingVoiceSearch = true
                            }
                            
                            FooterMenuItem(icon: "photo.stack.fill", title: "Story Lights", isSelected: selectedTab == 1) {
                                selectedTab = 1
                            }
                            
                            FooterMenuItem(icon: "info.circle.fill", title: "About", isSelected: selectedTab == 2) {
                                selectedTab = 2
                            }
                        }
                        .padding(.vertical, 12)
                        .padding(.horizontal, 8)
                        .background(
                            ZStack {
                                // Dark glass morphism effect for strong contrast
                                RoundedRectangle(cornerRadius: 0)
                                    .fill(
                                        LinearGradient(
                                            gradient: Gradient(colors: [
                                                Color.black.opacity(0.65),
                                                Color.black.opacity(0.75)
                                            ]),
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                
                                // Subtle blue highlight
                                LinearGradient(
                                    gradient: Gradient(colors: [
                                        Color.blue.opacity(0.20),
                                        Color.purple.opacity(0.15)
                                    ]),
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            }
                        )
                        .overlay(
                            // Top border glow
                            VStack {
                                Rectangle()
                                    .fill(
                                        LinearGradient(
                                            gradient: Gradient(colors: [
                                                Color.white.opacity(0.25),
                                                Color.white.opacity(0.05)
                                            ]),
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(height: 1)
                                    .blur(radius: 1.0)
                                Spacer()
                            }
                        )
                    }
                }

                if let toast = receivedStoryLightToast {
                    VStack {
                        ReceivedStoryLightToast(
                            model: toast,
                            onOpen: {
                                dismissReceivedStoryLightToast()
                                isShowingInbox = true
                            },
                            onDismiss: dismissReceivedStoryLightToast
                        )
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(20)
                }
            }
            .navigationBarTitle(navigationTitle, displayMode: .inline)
            .toolbarBackground(Color.black.opacity(0.6), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .alert("No Internet Connection",
                   isPresented: $showNetworkAlert) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(networkAlertMessage)
            }
        }
        .fullScreenCover(isPresented: $isShowingCamera) {
            CameraView(onCaptureCompleted: {
                // After taking a photo, always land on Capsule Repository.
                selectedTab = 1
            })
        }
        .sheet(isPresented: $isShowingGalleryImport) {
            GalleryPhotoImportView(onImportCompleted: {
                selectedTab = 1
            })
        }
        .fullScreenCover(isPresented: $isShowingVoiceSearch) {
            VoiceImageSearchView()
        }
        .sheet(isPresented: $isShowingInbox) {
            InboxView()
                .environmentObject(authManager)
        }
        .onAppear {
            if !networkMonitor.isConnected {
                showNetworkAlert = true
            }
        }
        .onChange(of: networkMonitor.isConnected) { _, isConnected in
            if !isConnected {
                showNetworkAlert = true
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await checkForPendingStoryLight() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openStoryLightRepository)) { _ in
            selectedTab = 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .localDataDidReset)) { _ in
            dismissReceivedStoryLightToast()
            isShowingInbox = false
            isCheckingInbox = false
        }
        .task(id: pendingInboxEligibilityKey) {
            guard canCheckInbox else { return }
            while !Task.isCancelled {
                await checkForPendingStoryLight()
                try? await Task.sleep(for: .seconds(45))
            }
        }
        .onDisappear { toastDismissTask?.cancel() }
    }
    
    private var navigationTitle: String {
        switch selectedTab {
        case 0: return "Lumistora"
        case 1: return "Story Light Repository"
        case 2: return "About"
        default: return ""
        }
    }
    
    private func performSearch() {
        searchResults = MetadataManager.shared.searchImages(query: searchText)
    }

    private func showReceivedStoryLightToast(named name: String) {
        toastDismissTask?.cancel()
        withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
            receivedStoryLightToast = ReceivedStoryLightToastModel(name: name)
        }
        toastDismissTask = Task {
            try? await Task.sleep(for: .seconds(4.5))
            guard !Task.isCancelled else { return }
            await MainActor.run { dismissReceivedStoryLightToast() }
        }
    }

    private func dismissReceivedStoryLightToast() {
        toastDismissTask?.cancel()
        withAnimation(.easeOut(duration: 0.24)) {
            receivedStoryLightToast = nil
        }
    }

    private var canCheckInbox: Bool {
        authManager.hasDurableIdentity
            && authManager.uid != nil
            && profile.hasUsername
            && networkMonitor.isConnected
            && scenePhase == .active
    }

    private var pendingInboxEligibilityKey: String {
        "\(authManager.uid ?? "signed-out")|\(profile.username ?? "no-profile")|\(networkMonitor.isConnected)"
    }

    @MainActor
    private func checkForPendingStoryLight() async {
        guard canCheckInbox, !isCheckingInbox, let uid = authManager.uid else { return }
        isCheckingInbox = true
        defer { isCheckingInbox = false }

        do {
            let items = try await CapsuleShareService.shared.inbox()
            guard !Task.isCancelled,
                  let item = PendingShareToastHistory.takeFirstUnseen(from: items, uid: uid) else {
                return
            }
            let name = StoryLightNaming.externalBaseName(
                senderName: nil,
                senderUsername: item.senderUsername
            )
            showReceivedStoryLightToast(named: name)
        } catch {
            // Inbox remains available from Settings. A background toast check must
            // never interrupt the user's current screen with a network error.
        }
    }
}

private enum PendingShareToastHistory {
    private static let keyPrefix = "lumistora.seenPendingShareToasts."
    private static let maximumRememberedShares = 200

    static func takeFirstUnseen(from items: [InboxItem], uid: String) -> InboxItem? {
        let key = keyPrefix + uid
        var seen = UserDefaults.standard.stringArray(forKey: key) ?? []
        let seenSet = Set(seen)
        guard let item = items.first(where: { !seenSet.contains($0.shareId) }) else { return nil }

        seen.append(item.shareId)
        if seen.count > maximumRememberedShares {
            seen.removeFirst(seen.count - maximumRememberedShares)
        }
        UserDefaults.standard.set(seen, forKey: key)
        return item
    }
}

private struct ReceivedStoryLightToastModel: Identifiable, Equatable {
    let id = UUID()
    let name: String
}

private struct ReceivedStoryLightToast: View {
    let model: ReceivedStoryLightToastModel
    var onOpen: () -> Void
    var onDismiss: () -> Void

    @State private var dragOffset: CGSize = .zero

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [.purple, .blue],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 42, height: 42)
                        Image(systemName: "sparkles.rectangle.stack.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("New Story Light waiting")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("\(model.name) · Tap to review")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New Story Light waiting. \(model.name)")
            .accessibilityHint("Opens the inbox so you can review it before accepting")

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .padding(8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss notification")
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.42), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.16), radius: 16, y: 8)
        .offset(x: dragOffset.width, y: min(dragOffset.height, 0))
        .opacity(max(0.25, 1 - abs(dragOffset.width) / 220))
        .gesture(
            DragGesture(minimumDistance: 10)
                .onChanged { dragOffset = $0.translation }
                .onEnded { value in
                    let shouldDismiss = abs(value.translation.width) > 70 || value.translation.height < -45
                    if shouldDismiss {
                        onDismiss()
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            dragOffset = .zero
                        }
                    }
                }
        )
    }
}

struct SearchBar: View {
    @Binding var text: String
    let onSearch: () -> Void
    @FocusState private var isFocused: Bool
    
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(Color.gray)
                .font(.system(size: 18))
            
            TextField("AI Search..", text: $text)
                .focused($isFocused)
                .autocapitalization(.none)
                .foregroundColor(.black)
                .tint(.black)
                .onSubmit(onSearch)
            
            if !text.isEmpty {
                Button(action: {
                    text = ""
                    isFocused = false
                }) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(Color.white.opacity(0.75))
                        .font(.system(size: 18))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            // Inner glowing search pill
            RoundedRectangle(cornerRadius: 16)
                .fill(
                    LinearGradient(
                        gradient: Gradient(colors: [
                            Color.blue.opacity(isFocused ? 0.55 : 0.40),
                            Color.purple.opacity(isFocused ? 0.55 : 0.40)
                        ]),
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(
                    Color(.darkGray).opacity(isFocused ? 0.9 : 0.8),
                    lineWidth: isFocused ? 2 : 1.5
                )
        )
        .shadow(color: Color.black.opacity(0.5), radius: isFocused ? 14 : 10, y: isFocused ? 7 : 5)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isFocused)
    }
}

struct SearchResultsList: View {
    let results: [ImageSearchResult]
    
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 16) {
            ForEach(results, id: \.imageId) { result in
                VStack(alignment: .leading, spacing: 8) {
                    Text(result.matchedText)
                        .font(.headline)
                        .fontWeight(.semibold)
                    Text(result.timestamp, style: .date)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: 16)
                            .fill(.thinMaterial)
                        
                        RoundedRectangle(cornerRadius: 16)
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
                    RoundedRectangle(cornerRadius: 16)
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
                .shadow(color: Color.black.opacity(0.08), radius: 10, y: 4)
                .padding(.horizontal)
            }
        }
        .padding(.vertical)
    }
}

struct EmptyStateView: View {
    var body: some View {
        VStack(spacing: 24) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            gradient: Gradient(colors: [
                                Color.blue.opacity(0.1),
                                Color.purple.opacity(0.1)
                            ]),
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 120, height: 120)
                    .blur(radius: 20)
                
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 64))
                    .foregroundStyle(
                        LinearGradient(
                            gradient: Gradient(colors: [.blue, .purple]),
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
            
            VStack(spacing: 8) {
                Text("No Photos Yet")
                    .font(.title2)
                    .fontWeight(.semibold)
                Text("Take some photos to get started!")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
        }
        .padding(40)
    }
}

struct FooterMenuItem: View {
    let icon: String
    let title: String
    let isSelected: Bool
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    if isSelected {
                        Circle()
                            .fill(
                                LinearGradient(
                                    gradient: Gradient(colors: [
                                        Color.blue.opacity(0.5),
                                        Color.purple.opacity(0.5)
                                    ]),
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 50, height: 50)
                            .blur(radius: 8)
                    }
                    
                    Image(systemName: icon)
                        .font(.system(size: isSelected ? 26 : 24, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(
                            isSelected ?
                            LinearGradient(
                                gradient: Gradient(colors: [.blue, .purple]),
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ) :
                            LinearGradient(
                                gradient: Gradient(colors: [
                                    Color(red: 0.70, green: 0.80, blue: 1.0),
                                    Color(red: 0.80, green: 0.75, blue: 1.0)
                                ]),
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }
                
                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .foregroundColor(isSelected ? Color.white : Color.white.opacity(0.8))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PlainButtonStyle())
    }
}

struct SettingsView: View {
    @State private var showingContactSheet = false
    @State private var showingAboutSheet = false
    @State private var isImportingTestImages = false
    @State private var importMessage = ""
    @State private var showImportAlert = false
    @State private var showingAccount = false
    @State private var showingReceive = false

    var body: some View {
        ZStack {
            // Keep About screen background clean and white
            Color.white
                .ignoresSafeArea()
            
            ScrollView {
                VStack(spacing: 24) {
                    // Lumistora Logo Section
                    VStack(spacing: 16) {
                        Image("LumistoraLogo")
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 140, height: 140)
                            .padding(.top, 16)
                    }
                    .padding(.vertical)

                    // Account & Sharing Section
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Account & Sharing")
                            .font(.headline)
                            .foregroundColor(.gray)
                            .fontWeight(.bold)
                            .padding(.horizontal)

                        VStack(spacing: 0) {
                            Button(action: { showingAccount = true }) {
                                settingsRow(icon: "person.crop.circle", title: "Account")
                            }
                            Divider().padding(.horizontal)
                            Button(action: { showingReceive = true }) {
                                settingsRow(icon: "tray.and.arrow.down", title: "Inbox")
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 16)
                                .fill(Color(red: 0.94, green: 0.94, blue: 0.96))
                        )
                        .shadow(color: Color.black.opacity(0.08), radius: 12, y: 6)
                    }

                    // Support Section
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Support")
                            .font(.headline)
                            .foregroundColor(.gray)
                            .fontWeight(.bold)
                            .padding(.horizontal)
                        
                        VStack(spacing: 0) {
                            Button(action: { showingContactSheet = true }) {
                                HStack {
                                    Image(systemName: "envelope.fill")
                                        .foregroundStyle(
                                            LinearGradient(
                                                gradient: Gradient(colors: [.blue, .purple]),
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                    Text("Contact Us")
                                        .foregroundColor(.gray)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(.secondary)
                                }
                                .padding()
                            }
                            
                            Divider()
                                .padding(.horizontal)
                                .background(Color.white.opacity(0.15))
                            
                            Button(action: { showingAboutSheet = true }) {
                                HStack {
                                    Image(systemName: "info.circle.fill")
                                        .foregroundStyle(
                                            LinearGradient(
                                                gradient: Gradient(colors: [.blue, .purple]),
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                    Text("About Us")
                                        .foregroundColor(.gray)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(.secondary)
                                }
                                .padding()
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 16)
                                .fill(Color(red: 0.94, green: 0.94, blue: 0.96)) // light gray tiles
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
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
                        .shadow(color: Color.black.opacity(0.08), radius: 12, y: 6)
                    }
                    
                    // Version info
                    Text("Version 1.0.0")
                        .font(.footnote)
                        .foregroundColor(.gray)
                        .padding(.top)
                }
                .padding()
            }
        }
        .sheet(isPresented: $showingContactSheet) {
            ContactView()
        }
        .sheet(isPresented: $showingAboutSheet) {
            AboutUsView()
        }
        .sheet(isPresented: $showingAccount) {
            NavigationStack {
                AccountSettingsView()
                    .environmentObject(AuthManager.shared)
            }
        }
        .sheet(isPresented: $showingReceive) {
            InboxView()
                .environmentObject(AuthManager.shared)
        }
    }

    @ViewBuilder
    private func settingsRow(icon: String, title: String) -> some View {
        HStack {
            Image(systemName: icon)
                .foregroundStyle(
                    LinearGradient(gradient: Gradient(colors: [.blue, .purple]),
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
            Text(title).foregroundColor(.gray)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.secondary)
        }
        .padding()
    }
}

struct ContactView: View {
    @Environment(\.dismiss) var dismiss
    @State private var message = ""
    @State private var replyEmail = ""
    @State private var isSending = false
    @State private var wasSent = false
    @State private var feedbackRequestID = UUID()
    @State private var errorMessage: String?
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: "envelope.circle.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(
                            LinearGradient(
                                gradient: Gradient(colors: [.blue, .purple]),
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .padding(.top, 24)

                    if wasSent {
                        VStack(spacing: 12) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 46))
                                .foregroundStyle(.green)
                            Text("Feedback sent")
                                .font(.title3.bold())
                            Text("Your message was delivered to the Lumistora team.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button("Send another message") {
                                message = ""
                                replyEmail = ""
                                feedbackRequestID = UUID()
                                wasSent = false
                            }
                            .buttonStyle(.bordered)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("How can we help?")
                                .font(.headline)
                            ZStack(alignment: .topLeading) {
                                if message.isEmpty {
                                    Text("Describe the issue or share your feedback…")
                                        .foregroundStyle(.tertiary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 14)
                                }
                                TextEditor(text: $message)
                                    .frame(minHeight: 150)
                                    .padding(6)
                                    .scrollContentBackground(.hidden)
                                    .background(Color.clear)
                            }
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                            )

                            Text("Reply email (optional)")
                                .font(.subheadline.weight(.medium))
                                .padding(.top, 4)
                            TextField("you@example.com", text: $replyEmail)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.emailAddress)
                                .textContentType(.emailAddress)
                                .padding(13)
                                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))

                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.footnote)
                                    .foregroundStyle(.red)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            Button(action: submitFeedback) {
                                HStack(spacing: 8) {
                                    if isSending { ProgressView().tint(.white) }
                                    Image(systemName: "paperplane.fill")
                                    Text(isSending ? "Sending…" : "Send feedback")
                                        .fontWeight(.semibold)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(isSending || message.trimmingCharacters(in: .whitespacesAndNewlines).count < 10)

                            Text("Messages are sent securely from the app. You can also email dev@lumistora.com.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
            }
            .background(Color(.systemBackground).ignoresSafeArea())
            .navigationTitle("Contact Us")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .interactiveDismissDisabled(isSending)
        }
    }

    private func submitFeedback() {
        let trimmedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedMessage.count >= 10, !isSending else { return }

        isSending = true
        errorMessage = nil
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = info?["CFBundleVersion"] as? String ?? "unknown"
        let request = FeedbackRequest(
            requestId: feedbackRequestID.uuidString,
            message: trimmedMessage,
            replyEmail: replyEmail.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            appVersion: "\(version) (\(build))",
            device: UIDevice.current.model,
            osVersion: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
        )

        Task {
            do {
                let _: FeedbackResponse = try await BackendClient.shared.post("v1/feedback", body: request)
                wasSent = true
            } catch {
                errorMessage = error.localizedDescription
            }
            isSending = false
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

struct AboutUsView: View {
    @Environment(\.dismiss) var dismiss
    @State private var showEmailCopiedAlert = false
    
    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 24) {
                    // App Logo
                    Image("LumistoraLogo")
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 100, height: 100)
                        .padding(.top, 20)
                    
                    // App Version
                    VStack(spacing: 4) {
                        Text("Version 1.0.0")
                            .font(.subheadline)
                            .foregroundColor(.gray)
                    }
                    
                    // Description
                    VStack(spacing: 16) {
                        descriptionSection(
                            title: "Our Mission",
                            content: "Lumistora is dedicated to revolutionizing the way people capture, organize, and explore their photo memories. We believe every photo tells a story worth preserving, and our goal is to make discovering those moments effortless."
                        )
                        
                        descriptionSection(
                            title: "What We Do",
                            content: "Lumistora combines intuitive design with powerful AI technology to help you organize and explore your photo collection. By analyzing images, the app can automatically identify objects, scenes, and content within your photos, making it easier to search, categorize, and rediscover your memories."
                        )
                        
                        descriptionSection(
                            title: "Privacy First",
                            content: "Your privacy is our top priority. Lumistora processes images only to analyze their visual content and generate labels that help organize your photo collection.\n\nWhen you choose to analyze a photo, the image may be securely sent to trusted AI services for processing. These images are used only for analysis and are not stored by Lumistora. We are committed to protecting your data and ensuring your memories remain private and secure."
                        )
                    }
                    .padding(.horizontal)
                    
                    // Social Links
                    VStack(spacing: 8) {
                        Text("Connect With Us")
                            .font(.headline)
                            .foregroundColor(.gray)
                            .fontWeight(.bold)
                            .padding(.top)
                        
                        HStack(spacing: 20) {
                            // Website
                            Button {
                                if let url = URL(string: "https://www.lumistora.com") {
                                    UIApplication.shared.open(url)
                                }
                            } label: {
                                Image(systemName: "link.circle.fill")
                                    .foregroundColor(.blue)
                            }
                            
                            // Copy support email
                            Button {
                                UIPasteboard.general.string = "dev@lumistora.com"
                                showEmailCopiedAlert = true
                            } label: {
                                Image(systemName: "envelope.circle.fill")
                                    .foregroundColor(.blue)
                            }
                        }
                        .font(.system(size: 30))
                    }
                    
                    // Copyright
                    Text("© 2026 Lumistora. All rights reserved.")
                        .font(.caption)
                        .foregroundColor(.gray)
                        .padding(.top)
                }
                .padding()
            }
            .background(Color.white.ignoresSafeArea())
            .navigationBarTitle("About Us", displayMode: .inline)
            .navigationBarItems(trailing: Button("Done") {
                dismiss()
            })
            .alert("Email Copied", isPresented: $showEmailCopiedAlert) {
                Button("OK", role: .cancel) { }
            } message: {
                Text("`dev@lumistora.com` has been copied. Please email to this address.")
            }
        }
    }
    
    private func descriptionSection(title: String, content: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .foregroundColor(.gray)
                .fontWeight(.bold)
            Text(content)
                .font(.body)
                .foregroundColor(.gray)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview {
    ContentView()
}
