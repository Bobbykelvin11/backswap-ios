import SwiftUI

struct SettingsSheet: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var hasToken = SceneGenerator.shared.hasToken
    @State private var customSpace = SceneGenerator.shared.customSpaceURL
    @State private var testing = false
    @State private var testResult = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("AI Scene uses free Hugging Face AI picture Spaces: FLUX.1 schnell first, then Z-Image Turbo, then a FLUX backup. No account or payment needed. Your video never leaves your iPhone — only the words you type are sent.")
                        .font(.system(size: 13)).foregroundColor(Theme.textDim)
                    Button {
                        testing = true; testResult = ""
                        Task {
                            let r = await SceneGenerator.shared.selfTest()
                            await MainActor.run { testResult = r; testing = false }
                        }
                    } label: {
                        HStack { Text("Test AI Scene"); Spacer(); if testing { ProgressView() } }
                    }
                    .disabled(testing)
                    if !testResult.isEmpty { Text(testResult).font(.system(size: 13)) }
                    Text(SceneGenerator.shared.status).font(.system(size: 12)).foregroundColor(Theme.textDim)
                } header: { Text("AI Scene (free)") }

                Section {
                    SecureField(hasToken ? "Token saved ✓ (paste to replace)" : "hf_… (optional)", text: $token)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    HStack {
                        Button("Save token") {
                            SceneGenerator.shared.setToken(token); token = ""; hasToken = SceneGenerator.shared.hasToken
                            app.show(hasToken ? "Hugging Face token saved in your Keychain." : "Token removed.", .success)
                        }
                        .disabled(token.trimmingCharacters(in: .whitespaces).isEmpty)
                        Spacer()
                        if hasToken {
                            Button("Remove", role: .destructive) { SceneGenerator.shared.setToken(""); hasToken = false }
                        }
                    }
                    Text("If the free AI gets busy, make a free account at huggingface.co → Settings → Access Tokens → New token (Read), and paste it here. It gives you your own free daily AI quota. Kept only in this iPhone's Keychain.")
                        .font(.system(size: 12)).foregroundColor(Theme.textDim)
                } header: { Text("Free Hugging Face token (optional)") }

                Section {
                    TextField("owner/space or Space link (optional)", text: $customSpace)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onSubmit { SceneGenerator.shared.customSpaceURL = customSpace }
                    Button("Save Space") { SceneGenerator.shared.customSpaceURL = customSpace; app.show("Saved. It's tried after the first two free Spaces.", .success) }
                    Text("Advanced: a text-to-image Space with an /infer (FLUX style) or /generate_image endpoint, e.g. your own duplicate.")
                        .font(.system(size: 12)).foregroundColor(Theme.textDim)
                } header: { Text("Your own AI Space (optional)") }

                Section {
                    Text("BackSwap cuts out people using Apple's on-device Vision AI. It works best with a clear person in frame; objects that aren't people (pets, products, cars) are not cut out and stay part of the background.")
                        .font(.system(size: 13)).foregroundColor(Theme.textDim)
                    Text("BackSwap 1.0 · 100% free · no account · no watermark").font(.system(size: 12)).foregroundColor(Theme.textDim)
                } header: { Text("About") }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
