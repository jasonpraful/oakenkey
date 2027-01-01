import AVFoundation
import SwiftUI
import UIKit

private struct EngineHostView: UIViewRepresentable {
    let engine: TinyASRWebEngine
    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 2, height: 2))
        view.isUserInteractionEnabled = false
        engine.mount(in: view)
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

struct HomeView: View {
    @EnvironmentObject private var store: ModelStore
    @StateObject private var engine = TinyASRWebEngine(store: .shared)
    @State private var micGranted: Bool = false
    @State private var scratchpadText: String = ""
    @State private var dictationBase: String = ""
    @State private var capturingDictation: Bool = false
    @State private var copiedBanner: Bool = false
    @State private var showKeyboardPreview: Bool = false
    @State private var previewKeyboardHeight: CGFloat = VoiceKeyboardView.compactHeight
    @StateObject private var previewAccess = KeyboardAccessState(hasFullAccess: true)
    @FocusState private var scratchpadFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            List {
                Section {
                    HStack {
                        Label("Microphone", systemImage: "mic.fill")
                        Spacer()
                        if micGranted {
                            Label("Allowed", systemImage: "checkmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(.green)
                        } else {
                            Button("Allow") {
                                requestMicPermission()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }

                    HStack {
                        Label("Language Packs", systemImage: "arrow.down.circle.fill")
                        Spacer()
                        if store.downloadedPacks.isEmpty {
                            Text("None installed")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("\(store.downloadedPacks.count) ready")
                                .font(.subheadline)
                                .foregroundStyle(.green)
                        }
                    }

                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        HStack {
                            Label("Enable Keyboard in Settings", systemImage: "gear")
                            Spacer()
                            Image(systemName: "arrow.up.forward.app")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Setup")
                } footer: {
                    Text("Typing works after you add the keyboard. Turn on Allow Full Access for dictation.")
                }

                Section {
                    Picker("Language", selection: $store.selectedLanguage) {
                        Text("Auto-Detect").tag("auto")
                        ForEach(availableLanguageCodes, id: \.self) { code in
                            Text(LanguageCatalog.displayName(forCode: code)).tag(code)
                        }
                    }

                    Toggle("Auto-Detect Spoken Language", isOn: $store.autoDetectEnabled)
                    Toggle("Also Copy to Clipboard", isOn: $store.autoCopyToClipboard)
                    Toggle("Clean Up Transcript", isOn: $store.cleanupTranscripts)
                } header: {
                    Text("Dictation")
                } footer: {
                    Text("Cleanup is optional and stays on this device. It removes filler words such as um and uh, and fixes capitalization after dictation. Saying a name plus emoji, such as smiley emoji, inserts that emoji.")
                }

                Section {
                    TextField("Tap here, switch to Oakenkey, then type or tap the mic…", text: $scratchpadText, axis: .vertical)
                        .lineLimit(1...8)
                        .focused($scratchpadFocused)
                        .id("try-dictation-field")

                    if case .finalizing = engine.state {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Transcribing…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if case .error(let message) = engine.state {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Button {
                        showKeyboardPreview = true
                    } label: {
                        Label("Preview Native Keyboard Pad", systemImage: "keyboard")
                    }

                    if !scratchpadText.isEmpty {
                        HStack {
                            Button {
                                UIPasteboard.general.string = scratchpadText
                                copiedBanner = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                    copiedBanner = false
                                }
                            } label: {
                                Label(copiedBanner ? "Copied" : "Copy Text", systemImage: copiedBanner ? "checkmark" : "doc.on.doc")
                            }

                            Spacer()

                            Button("Clear", role: .destructive) {
                                scratchpadText = ""
                            }
                        }
                    }
                } header: {
                    Text("Try Dictation")
                } footer: {
                    Text("Free unlimited dictation. Audio never leaves this device.")
                }

                LegalLinksSection()

                Color.clear
                    .frame(height: 88)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .accessibilityHidden(true)
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .scrollDismissesKeyboard(.interactively)
            .contentMargins(.bottom, scratchpadFocused ? 280 : 96, for: .scrollContent)
            .onChange(of: scratchpadFocused) { _, focused in
                guard focused else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("try-dictation-field", anchor: .top)
                    }
                }
            }
            .onChange(of: scratchpadText) { _, _ in
                guard scratchpadFocused else { return }
                proxy.scrollTo("try-dictation-field", anchor: .top)
            }
            .navigationTitle("Oakenkey")
            .background(EngineHostView(engine: engine).frame(width: 2, height: 2).opacity(0.02))
            .sheet(isPresented: $showKeyboardPreview) {
                NavigationStack {
                    VStack(spacing: 0) {
                        Form {
                            Section("Live Transcript Output") {
                                Text(scratchpadText.isEmpty ? "Tap the mic below…" : scratchpadText)
                                    .foregroundStyle(scratchpadText.isEmpty ? .secondary : .primary)
                            }
                        }
                        Divider()
                        VoiceKeyboardView(
                            engine: engine,
                            store: store,
                            access: previewAccess,
                            onSwitchToNativeKeyboard: { showKeyboardPreview = false },
                            onDismissKeyboard: { showKeyboardPreview = false },
                            onBackspace: {
                                if !scratchpadText.isEmpty { scratchpadText.removeLast() }
                            },
                            onInsertText: { scratchpadText += $0 },
                            onReturn: { scratchpadText += "\n" },
                            onCopyLast: {
                                guard !scratchpadText.isEmpty else { return false }
                                UIPasteboard.general.string = scratchpadText
                                return true
                            },
                            onUndoLast: { scratchpadText = "" },
                            dictationContext: { scratchpadText },
                            onPreferredHeightChange: { previewKeyboardHeight = $0 }
                        )
                        .frame(height: previewKeyboardHeight)
                        .animation(.easeInOut(duration: 0.2), value: previewKeyboardHeight)
                        .background(Color(uiColor: KeyboardChrome.fill))
                    }
                    .navigationTitle("Keyboard Preview")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showKeyboardPreview = false }
                        }
                    }
                }
            }
            .onAppear {
                refreshMicStatus()
                store.refreshDownloadedPacks()
                wireEngineCallbacks()
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-screenshotKeyboardPreview") {
                    showKeyboardPreview = true
                }
                #endif
            }
            .onChange(of: engine.state) { _, state in
                switch state {
                case .booting, .loadingModel, .listening:
                    if !capturingDictation {
                        dictationBase = scratchpadText
                        capturingDictation = true
                    }
                case .ready, .error:
                    capturingDictation = false
                case .finalizing:
                    capturingDictation = true
                }
            }
            .onChange(of: engine.livePartial) { _, _ in
                guard capturingDictation else { return }
                let live = [engine.sessionText, engine.livePartial]
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .joined(separator: engine.sessionText.hasSuffix("\n") || engine.livePartial.hasPrefix("\n") ? "" : " ")
                applySessionText(live)
            }
            .onChange(of: engine.sessionText) { _, text in
                guard capturingDictation, !text.isEmpty else { return }
                applySessionText(text)
            }
            }
        }
    }

    private var availableLanguageCodes: [String] {
        let codes = store.downloadedPacks.flatMap(\.langs)
        return Array(NSOrderedSet(array: codes).compactMap { $0 as? String })
    }

    private func wireEngineCallbacks() {
        engine.onCommittedText = { _ in
            applySessionText(engine.sessionText)
        }
        engine.onReplacedText = { fullText in
            applySessionText(fullText)
        }
        engine.onFinalizedText = { fullText in
            if !fullText.isEmpty {
                applySessionText(fullText)
                if store.autoCopyToClipboard {
                    UIPasteboard.general.string = fullText
                }
            }
        }
    }

    private func applySessionText(_ fullText: String) {
        let prefix = dictationBase
        if fullText.isEmpty {
            scratchpadText = prefix
            return
        }
        if prefix.isEmpty {
            scratchpadText = fullText
            return
        }
        scratchpadText = prefix + (prefix.last?.isWhitespace == true ? "" : " ") + fullText
    }

    private func refreshMicStatus() {
        if #available(iOS 17.0, *) {
            micGranted = AVAudioApplication.shared.recordPermission == .granted
        } else {
            micGranted = AVAudioSession.sharedInstance().recordPermission == .granted
        }
    }

    private func requestMicPermission() {
        if #available(iOS 17.0, *) {
            AVAudioApplication.requestRecordPermission { granted in
                Task { @MainActor in micGranted = granted }
            }
        } else {
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                Task { @MainActor in micGranted = granted }
            }
        }
    }
}
