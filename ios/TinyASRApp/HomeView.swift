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
    let onShowLanguages: () -> Void

    @EnvironmentObject private var store: ModelStore
    @ObservedObject private var history = ClipboardHistory.shared
    @ObservedObject private var microphones = Microphones.shared
    @ObservedObject private var dictionary = PersonalDictionary.shared
    @ObservedObject private var details = MyDetailsStore.shared
    @StateObject private var engine = TinyASRWebEngine(store: .shared)
    @Environment(\.scenePhase) private var scenePhase
    @State private var haptics = OakHaptics()
    @State private var editingLifetime = false
    @State private var showPasteGuide = false
    @State private var micGranted: Bool = false
    @State private var scratchpadText: String = ""
    @State private var dictationBase: String = ""
    @State private var capturingDictation: Bool = false
    @State private var copiedBanner: Bool = false
    @State private var showKeyboardPreview: Bool = false
    @StateObject private var previewAssistant = TypingAssistant()
    @StateObject private var previewAccess = KeyboardAccessState(hasFullAccess: true)
    @FocusState private var scratchpadFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            List {
                Section {
                    if micGranted {
                        Picker(selection: $store.microphone) {
                            MicrophoneChoices(microphones: microphones, chosen: store.microphone)
                        } label: {
                            Label("Microphone", systemImage: "mic.fill")
                        }
                    } else {
                        HStack {
                            Label("Microphone", systemImage: "mic.fill")
                            Spacer()
                            Button("Allow") {
                                requestMicPermission()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }

                    Button(action: onShowLanguages) {
                        HStack {
                            Label("Language Packs", systemImage: "arrow.down.circle.fill")
                            Spacer()
                            if store.downloadedPacks.isEmpty {
                                Text("None installed")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            } else if store.betterPack != nil {
                                Text("Update available")
                                    .font(.subheadline)
                                    .foregroundStyle(Color.accentColor)
                            } else {
                                Text("\(store.downloadedPacks.count) ready")
                                    .font(.subheadline)
                                    .foregroundStyle(.green)
                            }
                            Image(systemName: "chevron.forward")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        // The gap between the label and the count is tappable too.
                        .contentShape(Rectangle())
                    }
                    .tint(.primary)
                    .accessibilityHint("Opens the Languages tab")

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
                    Text("Typing works after you add the keyboard. Turn on Allow Full Access for dictation. If the microphone you choose is not connected, iOS picks one.")
                }

                Section {
                    Picker("Language", selection: $store.selectedLanguage) {
                        Text("Auto-Detect").tag("auto")
                        ForEach(availableLanguageCodes, id: \.self) { code in
                            Text(LanguageCatalog.displayName(forCode: code)).tag(code)
                        }
                    }

                    Picker("Style", selection: $store.dictationStyle) {
                        ForEach(DictationStyle.allCases) { Text($0.name).tag($0) }
                    }
                    Text(store.dictationStyle.apply(DictationStyle.sample))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Example: \(store.dictationStyle.apply(DictationStyle.sample))")

                    Toggle("Auto-Detect Spoken Language", isOn: $store.autoDetectEnabled)
                    Toggle("Also Copy to Clipboard", isOn: $store.autoCopyToClipboard)
                    Toggle("Clean Up Transcript", isOn: $store.cleanupTranscripts)
                    Toggle("Format Spoken Lists", isOn: $store.formatLists)
                    NavigationLink {
                        DictionaryView()
                    } label: {
                        LabeledContent("Dictionary", value: dictionary.entries.isEmpty ? "Add words" : "\(dictionary.entries.count)")
                    }
                } header: {
                    Text("Dictation")
                } footer: {
                    Text("Cleanup is optional and stays on this device. It removes filler words such as um and uh, and fixes capitalization after dictation. Saying a name plus emoji, such as smiley emoji, inserts that emoji. Saying “one, buy milk, two, call the bank” makes a numbered list. Dictionary teaches Oakenkey names and words it gets wrong.")
                }

                Section {
                    Toggle("Swipe to Type", isOn: $store.swipesToType)
                    Toggle("Auto-Correction", isOn: $store.autocorrects)
                    Toggle("Suggestions", isOn: $store.showsSuggestions)
                    Toggle("Text Replacements", isOn: $store.usesTextReplacements)
                    NavigationLink {
                        MyDetailsView()
                    } label: {
                        LabeledContent("My Details", value: details.details.isEmpty ? "Add" : store.suggestsDetails ? "On" : "Off")
                    }
                    Toggle("Auto-Capitalization", isOn: $store.autocapitalizes)
                    Toggle("“.” Shortcut", isOn: $store.fullStopShortcut)
                } header: {
                    Text("Typing")
                } footer: {
                    Text("Swipe to Type lets you slide from letter to letter and lift to finish a word. Press delete right after a correction to get back what you typed. Oakenkey remembers and leaves that word alone. Text Replacements come from iOS Settings and work when you dictate too. My Details fills in your name, email and address in forms. Double-tap space for a full stop.")
                }

                // No iPad can vibrate.
                if UIDevice.current.userInterfaceIdiom == .phone {
                    Section {
                        hapticPicker("Keys", selection: $store.keyHaptics)
                            .onChange(of: store.keyHaptics) { _, _ in haptics.play(.key) }
                        hapticPicker("Space Bar", selection: $store.spaceHaptics)
                            .onChange(of: store.spaceHaptics) { _, _ in haptics.play(.press) }
                    } header: {
                        Text("Haptics")
                    } footer: {
                        Text("You feel each strength as you choose it. Space Bar also covers holding it to talk. Haptics in the keyboard need Allow Full Access.")
                    }
                }

                Section {
                    Picker("Save", selection: scopeChoice) {
                        ForEach(ClipboardHistory.Scope.allCases) { Text($0.name).tag($0) }
                    }
                    if history.scope == .everything {
                        Button("Allow Paste in Settings…") { showPasteGuide = true }
                    }
                    if history.isEnabled {
                        Button { editingLifetime = true } label: {
                            LabeledContent("Delete After", value: history.lifetimeText)
                        }
                        .tint(.primary)
                    }
                    if !history.items.isEmpty {
                        Button("Clear Clipboard History", role: .destructive) { history.clear() }
                    }
                } header: {
                    Text("Clipboard")
                } footer: {
                    Text("Tap the clipboard icon on the keyboard to open your saved history. All Apps saves text you copied anywhere, when you next open the keyboard. iOS only shows Oakenkey your latest copy. The last \(ClipboardHistory.maxUnpinned) items are kept on this device. Older ones are deleted the next time Oakenkey opens, except ones you pin. Off deletes the history.")
                }

                Section {
                    TextField("Tap here, switch to Oakenkey, then type or hold the oak key…", text: $scratchpadText, axis: .vertical)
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
            .sheet(isPresented: $showPasteGuide) { PasteGuideView(history: history) }
            .sheet(isPresented: $editingLifetime) { ClipboardLifetimeView(history: history) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    history.reload()
                    microphones.refresh()
                }
            }
            .sheet(isPresented: $showKeyboardPreview) {
                NavigationStack {
                    VStack(spacing: 0) {
                        Form {
                            Section("Live Transcript Output") {
                                Text(scratchpadText.isEmpty ? "Hold the oak key below…" : scratchpadText)
                                    .foregroundStyle(scratchpadText.isEmpty ? .secondary : .primary)
                            }
                        }
                        Divider()
                        VoiceKeyboardView(
                            engine: engine,
                            store: store,
                            access: previewAccess,
                            history: history,
                            assistant: previewAssistant,
                            connectGlobe: { $0.addAction(UIAction { _ in showKeyboardPreview = false }, for: .touchUpInside) },
                            onDismissKeyboard: { showKeyboardPreview = false },
                            onDelete: { unit in
                                if !scratchpadText.isEmpty { scratchpadText.removeLast(unit.count(before: scratchpadText)) }
                            },
                            onInsertText: { scratchpadText += $0 },
                            onReturn: { scratchpadText += "\n" },
                            onSwipe: { words in
                                if let last = scratchpadText.last, !last.isWhitespace { scratchpadText += " " }
                                scratchpadText += words[0]
                            },
                            onPasteText: { scratchpadText += $0 },
                            onUndoLast: { scratchpadText = "" },
                            dictationContext: { scratchpadText }
                        )
                        .frame(height: VoiceKeyboardView.height)
                        .background(Color(uiColor: KeyboardChrome.previewPanel))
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
                history.reload()
                microphones.refresh()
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

    /// All Apps needs a word first. It turns on from the guide, not from here.
    private var scopeChoice: Binding<ClipboardHistory.Scope> {
        Binding {
            history.scope
        } set: { scope in
            if scope == .everything, history.scope != .everything {
                showPasteGuide = true
            } else {
                history.scope = scope
            }
        }
    }

    private func hapticPicker(_ title: String, selection: Binding<HapticStrength>) -> some View {
        Picker(title, selection: selection) {
            ForEach(HapticStrength.allCases) { Text($0.name).tag($0) }
        }
    }

    private var availableLanguageCodes: [String] {
        store.languageChoices.map(\.code)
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
                history.recordDictation(fullText, alsoCopy: store.autoCopyToClipboard)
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
                Task { @MainActor in
                    micGranted = granted
                    microphones.refresh()
                }
            }
        } else {
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                Task { @MainActor in
                    micGranted = granted
                    microphones.refresh()
                }
            }
        }
    }
}
