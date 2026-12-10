//
//  ReportSheet.swift
//  Lumistora
//
//  Lets a user report a received capsule for objectionable content (Guideline 1.2).
//

import SwiftUI

struct ReportSheet: View {
    let shareId: String?
    let senderId: String?
    let senderName: String?
    var senderUsername: String? = nil
    var commentId: String? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var reason: ModerationService.ReportReason = .sexual
    @State private var note: String = ""
    @State private var submitting = false
    @State private var submitted = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                if submitted {
                    Section {
                        Label("Report submitted. Our team reviews reports within 24 hours.",
                              systemImage: "checkmark.circle")
                    }
                } else {
                    Section("Reason") {
                        Picker("Reason", selection: $reason) {
                            ForEach(ModerationService.ReportReason.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.inline)
                    }
                    Section("Details (optional)") {
                        TextField("Add anything that helps us review", text: $note, axis: .vertical)
                            .lineLimit(3...6)
                    }
                    Section {
                        Button(role: .destructive) { submit() } label: {
                            if submitting { ProgressView() } else { Text("Submit report") }
                        }
                        .disabled(submitting)
                    }
                    if let errorMessage {
                        Section { Text(errorMessage).foregroundColor(.red).font(.footnote) }
                    }
                }
            }
            .navigationTitle(commentId == nil ? "Report capsule" : "Report comment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }

    private func submit() {
        submitting = true
        errorMessage = nil
        Task {
            do {
                try await ModerationService.shared.reportCapsule(
                    shareId: shareId, senderId: senderId, senderName: senderName,
                    senderUsername: senderUsername, reason: reason, note: note, commentId: commentId)
                submitted = true
            } catch {
                errorMessage = error.localizedDescription
            }
            submitting = false
        }
    }
}
