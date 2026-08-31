import Testing
import UIKit
import FirebaseAuth
@testable import Lumistora

@MainActor
struct PhoneAuthBridgeIntegrationTests {
    @Test
    func firebaseNotificationProbeReachesSwiftUIAppDelegate() async {
        for _ in 0..<100 where !AuthManager.shared.isPhoneAuthReady {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(AuthManager.shared.isPhoneAuthReady)

        let selector = #selector(UIApplicationDelegate.application(
            _:didReceiveRemoteNotification:fetchCompletionHandler:
        ))
        #expect(UIApplication.shared.delegate?.responds(to: selector) == true)

        // This is a reserved NANP number and cannot receive an SMS. Disabling
        // app verification keeps this check focused on Firebase's delegate probe.
        Auth.auth().settings?.isAppVerificationDisabledForTesting = true
        do {
            _ = try await PhoneAuthProvider.provider().verifyPhoneNumber(
                "+16505550100",
                uiDelegate: nil
            )
        } catch {
            let nsError = error as NSError
            #expect(nsError.code != AuthErrorCode.notificationNotForwarded.rawValue)
        }
    }
}
