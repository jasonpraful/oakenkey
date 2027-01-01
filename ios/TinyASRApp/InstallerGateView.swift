import SwiftUI

struct InstallerGateView: View {
    let onAccept: () -> Void
    @State private var accepted = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Before you use Oakenkey")
                        .font(.title2.weight(.semibold))

                    Text("Oakenkey is a free keyboard for typing and dictation. Dictation is unlimited and runs on this device. There is no subscription, no account, and no paid dictation tier. Language packs are free downloads from Hugging Face. Each pack is about 30–38 MB. Downloading every pack is about 1.3 GB. The app asks for confirmation and shows the size before any download starts.")
                        .foregroundStyle(.secondary)

                    Text("No responsibility and no liability")
                        .font(.headline)

                    Text(LegalCopy.indemnity)
                        .font(.body)

                    Text("Dictation needs Microphone permission and Allow Full Access. Typing works without Full Access and without a network connection. Also Copy to Clipboard is on by default and can be turned off in the app. Clipboard history keeps recent dictations and copied text on this device for up to 24 hours, and can also be turned off.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 8) {
                        Link("Privacy Policy", destination: LegalCopy.privacyURL)
                        Link("Terms and Indemnity", destination: LegalCopy.termsURL)
                        Link("Support", destination: LegalCopy.supportURL)
                    }

                    Toggle(isOn: $accepted) {
                        Text("I have read and agree to the terms, including that the developer accepts no responsibility and is not liable for anything.")
                    }
                    .toggleStyle(.switch)

                    Button("Agree and Continue") {
                        onAccept()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!accepted)
                    .frame(maxWidth: .infinity)
                }
                .padding(20)
            }
            .navigationTitle("Oakenkey")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
