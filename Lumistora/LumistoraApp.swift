//
//  LumistoraApp.swift
//  Lumistora
//

import SwiftUI
import UIKit
import os.log
import FirebaseCore
import FirebaseAppCheck
import FirebaseAuth
import FirebaseCrashlytics

/// Explicitly bridges application callbacks into Firebase phone auth.
///
/// Lumistora disables Firebase's app-delegate proxy in Info.plist because its
/// notification-forwarding probe is unreliable with the SwiftUI app lifecycle.
/// A device token is retained at launch and only passed to Firebase when phone
/// verification begins, after Firebase Auth has finished initializing. The
/// Simulator never forwards its token because Firebase uses reCAPTCHA there.
final class AppDelegate: NSObject, UIApplicationDelegate {
    private let logger = Logger(subsystem: "com.lumistora.lumistora", category: "PhoneAuth")

    #if !targetEnvironment(simulator)
    private var pendingAPNSToken: Data?
    private var shouldForwardAPNSToken = false
    #endif

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Silent APNs app verification does not require a visible notification
        // permission prompt, but the app must register before the first daily
        // phone-auth challenge can arrive.
        application.registerForRemoteNotifications()
        return true
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        #if !targetEnvironment(simulator)
        pendingAPNSToken = deviceToken
        forwardPendingAPNSTokenIfReady()
        #endif
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        logger.error("APNs registration failed: \(error.localizedDescription, privacy: .public)")
    }

    // Firebase Auth probes this exact Objective-C delegate selector before it
    // starts phone verification. The Swift concurrency overload does not respond
    // to that selector, so using it causes FIRAuthErrorCodeNotificationNotForwarded.
    func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler:
                     @escaping (UIBackgroundFetchResult) -> Void) {
        if Auth.auth().canHandleNotification(userInfo) {
            completionHandler(.noData)
            return
        }
        completionHandler(.noData)
    }

    // Required for the reCAPTCHA fallback when Firebase delegate swizzling is
    // disabled. SwiftUI's onOpenURL remains as a scene-level fallback as well.
    func application(_ application: UIApplication,
                     open url: URL,
                     options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        Auth.auth().canHandle(url)
    }

    /// Called immediately before requesting a verification code. On a physical
    /// device this releases the token captured during launch; on the Simulator
    /// it simply ensures registration remains active for lifecycle parity.
    @MainActor
    func prepareForPhoneVerification() {
        UIApplication.shared.registerForRemoteNotifications()
        #if !targetEnvironment(simulator)
        shouldForwardAPNSToken = true
        forwardPendingAPNSTokenIfReady()
        #endif
    }

    #if !targetEnvironment(simulator)
    private func forwardPendingAPNSTokenIfReady() {
        guard shouldForwardAPNSToken, let pendingAPNSToken else { return }
        Auth.auth().setAPNSToken(pendingAPNSToken, type: .unknown)
        self.pendingAPNSToken = nil
    }
    #endif
}

@main
struct LumistoraApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let logger = Logger(subsystem: "com.lumistora.lumistora", category: "App")
    @StateObject private var networkMonitor = NetworkMonitor.shared
    @StateObject private var authManager = AuthManager.shared

    init() {
        // App Check factory MUST be set before Firebase is configured.
        AppCheck.setAppCheckProviderFactory(LumistoraAppCheckFactory())
        FirebaseApp.configure()
        InstallationLifecycle.prepareAfterFirebaseConfiguration()
        Crashlytics.crashlytics().setCustomValue("swiftui", forKey: "app_lifecycle")
        // Establish identity on the main actor once configuration is complete.
        Task { @MainActor in AuthManager.shared.start() }
        logger.info("🚀 Lumistora app initializing...")
    }

    var body: some Scene {
        WindowGroup {
            SplashScreenView()
                .environmentObject(networkMonitor)
                .environmentObject(authManager)
                // Phone-auth reCAPTCHA fallback routes its callback URL back here.
                .onOpenURL { url in _ = Auth.auth().canHandle(url) }
        }
    }
}
