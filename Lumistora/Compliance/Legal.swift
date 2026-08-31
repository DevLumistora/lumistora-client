//
//  Legal.swift
//  Lumistora
//
//  EULA / privacy acceptance and links. Apple Guideline 1.2 (UGC) requires a
//  EULA the user agrees to before posting or sharing content. We gate the first
//  share/receive on acceptance and surface the documents in Settings.
//

import SwiftUI

enum LegalLinks {
    // CONFIG: replace with your hosted documents (see CONFIGURATION.md).
    static let privacyPolicy = URL(string: "https://lumistora.app/privacy")!
    static let termsOfUse = URL(string: "https://lumistora.app/terms")!
    // Apple's standard EULA is acceptable if you don't host your own:
    // https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
    // Keep the public support address aligned with the inbox used by the
    // feedback service and Contact Us screen.
    static let supportEmail = "dev@lumistora.com"
}

enum LegalAcceptance {
    static let acceptedKey = "lumistora.legalAccepted.v1"

    static var hasAccepted: Bool {
        UserDefaults.standard.bool(forKey: acceptedKey)
    }

    static func accept() {
        UserDefaults.standard.set(true, forKey: acceptedKey)
    }
}

/// Shown before a user's first share/receive. Presenting a clear agreement plus
/// the zero-tolerance stance on objectionable content satisfies Guideline 1.2.
struct LegalGateView: View {
    let onAccept: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Before you share")
                        .font(.title2).bold()

                    Text("Lumistora lets you send and receive capsules of photos. To keep everyone safe, you must agree to our terms.")
                        .foregroundColor(.secondary)

                    Label("There is zero tolerance for objectionable content or abusive behavior.",
                          systemImage: "exclamationmark.shield")
                    Label("You can report content and block users at any time.",
                          systemImage: "hand.raised")
                    Label("Only share photos you have the right to share.",
                          systemImage: "checkmark.seal")

                    VStack(alignment: .leading, spacing: 8) {
                        Link("Terms of Use (EULA)", destination: LegalLinks.termsOfUse)
                        Link("Privacy Policy", destination: LegalLinks.privacyPolicy)
                    }
                    .padding(.top, 4)
                }
                .padding()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Agree & Continue") {
                        LegalAcceptance.accept()
                        onAccept()
                    }
                    .bold()
                }
            }
        }
    }
}
