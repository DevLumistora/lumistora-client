//
//  SignInPromptView.swift
//  Lumistora
//
//  Reusable Sign in with Apple prompt, used to *optionally link* Apple to an
//  account whose primary identity is a verified phone number. Uses Apple's
//  official button (required by the HIG) and routes the result through
//  AuthManager so the account is upgraded/linked in place.
//

import SwiftUI
import AuthenticationServices

struct SignInPromptView: View {
    @EnvironmentObject private var auth: AuthManager
    var title: String = "Link Apple"
    var subtitle: String = "Optionally add Sign in with Apple so you can recover this account on a new device."
    var onSignedIn: () -> Void = {}

    @State private var working = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.shield")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            Text(title).font(.title3).bold()
            Text(subtitle)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)

            SignInWithAppleButton(.signIn) { request in
                auth.configureAppleRequest(request)
            } onCompletion: { result in
                handle(result)
            }
            .signInWithAppleButtonStyle(.black)
            .frame(height: 48)
            .padding(.horizontal)
            .disabled(working)

            if working { ProgressView() }
            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundColor(.red)
                    .multilineTextAlignment(.center).padding(.horizontal)
            }

            Text("Sign in with Apple can hide your email and never shares your password.")
                .font(.caption2).foregroundColor(.secondary)
                .multilineTextAlignment(.center).padding(.horizontal)
        }
        .padding()
    }

    private func handle(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code == .canceled { return }
            errorMessage = error.localizedDescription
        case .success(let authorization):
            working = true
            errorMessage = nil
            Task {
                do {
                    try await auth.finishAppleSignIn(authorization)
                    onSignedIn()
                } catch {
                    errorMessage = error.localizedDescription
                }
                working = false
            }
        }
    }
}
