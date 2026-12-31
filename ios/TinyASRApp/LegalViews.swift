import SwiftUI

struct LegalLinksSection: View {
    var body: some View {
        Section {
            Link("Privacy Policy", destination: LegalCopy.privacyURL)
            Link("Terms and Indemnity", destination: LegalCopy.termsURL)
            Link("Support", destination: LegalCopy.supportURL)
            NavigationLink("Open Source Licenses") {
                LicensesView()
            }
        } header: {
            Text("Legal")
        } footer: {
            Text(LegalCopy.affiliation + "\n\n" + LegalCopy.indemnity)
        }
    }
}

struct LicensesView: View {
    var body: some View {
        List {
            Section("TinyASR") {
                Text("TinyASR models and runtime are licensed under the Apache License 2.0. Source: huggingface.co/TelegramMessenger/TinyASR")
                Text(Self.licenseText(named: "NOTICE"))
                    .font(.caption)
                    .textSelection(.enabled)
                Text(Self.licenseText(named: "LICENSE-Apache-2.0"))
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }
            Section("Silero VAD") {
                Text("Voice activity detection uses Silero VAD, licensed under the MIT License.")
                Text(Self.licenseText(named: "LICENSE-Silero-MIT"))
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }
            Section("Training data") {
                Text("TinyASR models were trained primarily on YODAS: Youtube-Oriented Dataset for Audio and Speech, by Li, Xinjian; Takamichi, Shinnosuke; Saeki, Takaaki; Chen, William; Shiota, Sayaka; and Watanabe, Shinji. YODAS is licensed under Creative Commons Attribution 3.0.")
                Link("YODAS dataset", destination: URL(string: "https://huggingface.co/datasets/espnet/yodas3")!)
                Link("CC BY 3.0 license", destination: URL(string: "https://creativecommons.org/licenses/by/3.0/")!)
                Text("The Uzbek model was trained in collaboration with kotib.ai, which contributed to dataset collection and benchmarking.")
            }
        }
        .navigationTitle("Licenses")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static func licenseText(named name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "License text is unavailable in this build."
        }
        return text
    }
}
