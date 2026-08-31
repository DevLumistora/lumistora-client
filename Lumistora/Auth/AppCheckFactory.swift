//
//  AppCheckFactory.swift
//  Lumistora
//
//  Supplies the Firebase App Check provider. Production uses App Attest (a
//  hardware-backed attestation that the request comes from a genuine build of
//  this app on a real device). DEBUG builds use the debug provider so the
//  simulator works — print the debug token once and register it in the Firebase
//  console (see CONFIGURATION.md).
//

import Foundation
import FirebaseCore
import FirebaseAppCheck

final class LumistoraAppCheckFactory: NSObject, AppCheckProviderFactory {
    func createProvider(with app: FirebaseApp) -> AppCheckProvider? {
        #if DEBUG
        let provider = AppCheckDebugProvider(app: app)
        // Surface the debug token loudly so it can be registered in the Firebase
        // console (App Check → Apps → Manage debug tokens). Without this
        // registration the debug provider gets a 403 "App attestation failed".
        if let token = provider?.localDebugToken() {
            print("""

            ┌───────────────────────────────────────────────────────────────┐
            │ 🔑 App Check debug token (register this in the Firebase console)│
            │    App Check → Apps → your app → ⋮ → Manage debug tokens        │
            └───────────────────────────────────────────────────────────────┘
            \(token)

            """)
        }
        return provider
        #else
        // App Attest is available on iOS 14+. Devices that don't support it fall
        // back to DeviceCheck automatically when configured in the console.
        if #available(iOS 14.0, *) {
            return AppAttestProvider(app: app)
        }
        return DeviceCheckProvider(app: app)
        #endif
    }
}
