import SwiftUI
import UIKit

/// Full Access can change after the keyboard is on screen. The controller
/// publishes it so the voice pad does not re-read UIKit during every audio tick.
@MainActor
final class KeyboardAccessState: ObservableObject {
    @Published var hasFullAccess: Bool

    init(hasFullAccess: Bool) {
        self.hasFullAccess = hasFullAccess
    }
}

/// Oakenkey voice pad. Idle, listening, and finishing share one fixed height.
struct VoiceKeyboardView: View {
    @ObservedObject var engine: TinyASRWebEngine
    @ObservedObject var store: ModelStore
    @ObservedObject var access: KeyboardAccessState

    let onSwitchToNativeKeyboard: () -> Void
    let onDismissKeyboard: () -> Void
    let onBackspace: () -> Void
    var onInsertText: (String) -> Void = { _ in }
    var onReturn: () -> Void = {}
    let onCopyLast: () -> Bool
    let onUndoLast: () -> Void
    var dictationContext: () -> String = { "" }
    var onStartDictation: () -> Void = {}
    var onPreferredHeightChange: (CGFloat) -> Void = { _ in }

    @State private var didCopy = false
    @State private var hasLastTranscript = false
    @State private var meterLevel: CGFloat = 0.08
    @State private var showTyping = false
    @State private var typingOnEmoji = false

    private let impact = UIImpactFeedbackGenerator(style: .medium)

    var body: some View {
        VStack(spacing: 6) {
            topBar

            if showTyping || !access.hasFullAccess {
                TypingKeysView(
                    onInsertText: onInsertText,
                    onBackspace: onBackspace,
                    onReturn: onReturn,
                    onEmojiChange: { typingOnEmoji = $0 }
                )
                .padding(.top, 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                if !access.hasFullAccess {
                    Text("Typing works without Full Access. Dictation needs Allow Full Access.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 4)
                }
            } else {
                transcriptPanel
                voicePad
                editRow
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(uiColor: KeyboardChrome.fill))
        .ignoresSafeArea()
        .onAppear {
            if !access.hasFullAccess { showTyping = true }
            onPreferredHeightChange(preferredKeyboardHeight)
            if screenshotLiveTranscript != nil {
                meterLevel = 0.62
                hasLastTranscript = true
            }
        }
        .onChange(of: preferredKeyboardHeight) { _, height in
            onPreferredHeightChange(height)
        }
        .onChange(of: showTyping) { _, typing in
            if !typing { typingOnEmoji = false }
            onPreferredHeightChange(preferredKeyboardHeight)
        }
        .onChange(of: typingOnEmoji) { _, _ in
            onPreferredHeightChange(preferredKeyboardHeight)
        }
        .onChange(of: access.hasFullAccess) { _, granted in
            if !granted { showTyping = true }
            onPreferredHeightChange(preferredKeyboardHeight)
        }
        .onChange(of: isListening) { _, listening in
            if !listening {
                meterLevel = 0.08
            }
        }
        .onChange(of: liveDisplayText) { _, text in
            if !text.isEmpty {
                hasLastTranscript = true
            }
        }
        .onChange(of: engine.audioLevel) { _, level in
            guard isListening else { return }
            followLevel(level)
        }
        .task(id: isListening) {
            guard isListening else { return }
            while !Task.isCancelled && isListening {
                followLevel(engine.audioLevel)
                try? await Task.sleep(for: .milliseconds(40))
            }
            meterLevel = 0.08
        }
    }

    static let compactHeight: CGFloat = 260
    static let typingHeight: CGFloat = 260
    static let emojiHeight: CGFloat = 304

    private var preferredKeyboardHeight: CGFloat {
        if showTyping || !access.hasFullAccess {
            return typingOnEmoji ? Self.emojiHeight : Self.typingHeight
        }
        return Self.compactHeight
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Menu {
                Button {
                    store.selectedLanguage = "auto"
                } label: {
                    Label("Auto-Detect", systemImage: store.selectedLanguage == "auto" ? "checkmark" : "waveform")
                }

                if !store.downloadedPacks.isEmpty {
                    Divider()
                    ForEach(availableLanguageCodes, id: \.self) { code in
                        Button {
                            store.selectedLanguage = code
                        } label: {
                            Label(
                                LanguageCatalog.displayName(forCode: code),
                                systemImage: store.selectedLanguage == code ? "checkmark" : "globe"
                            )
                        }
                    }
                }
            } label: {
                Label(activeLanguageLabel, systemImage: "globe")
                    .font(.footnote.weight(.medium))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)

            Spacer(minLength: 4)

            Button(typingVisible ? "Dictate" : "Type") {
                if typingVisible, access.hasFullAccess {
                    showTyping = false
                } else {
                    enterTyping()
                }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .disabled(!access.hasFullAccess)

            transcriptActions
                .opacity(showTranscriptActions ? 1 : 0)
                .disabled(!showTranscriptActions)
                .allowsHitTesting(showTranscriptActions)
                .accessibilityHidden(!showTranscriptActions)

            Button(action: onDismissKeyboard) {
                Image(systemName: "keyboard.chevron.compact.down")
                    .font(.footnote.weight(.medium))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .accessibilityLabel("Hide keyboard")
        }
    }

    private var transcriptActions: some View {
        HStack(spacing: 8) {
            Button {
                if onCopyLast() {
                    didCopy = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { didCopy = false }
                }
            } label: {
                Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                    .font(.footnote.weight(.medium))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .accessibilityLabel(didCopy ? "Copied" : "Copy")

            Button {
                onUndoLast()
                hasLastTranscript = false
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.footnote.weight(.medium))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .accessibilityLabel("Undo last dictation")
        }
    }

    private var transcriptPanel: some View {
        Text(transcriptCaption)
            .font(.subheadline)
            .foregroundStyle(liveDisplayText.isEmpty ? Color.secondary : Color.primary)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40, alignment: .center)
            .accessibilityLabel(liveDisplayText.isEmpty ? transcriptCaption : "Live transcript, \(liveDisplayText)")
    }

    private var voicePad: some View {
        VStack(spacing: 4) {
            Text(statusLine)
                .font(.caption.weight(.semibold))
                .foregroundStyle(statusColor)
                .frame(maxWidth: .infinity)
                .frame(height: 16)
                .lineLimit(1)

            HStack(spacing: 14) {
                VoiceLevelMeter(level: meterDisplayLevel, active: isListening)
                micButton
                VoiceLevelMeter(level: meterDisplayLevel, active: isListening, mirrored: true)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
    }

    private var micButton: some View {
        Button(action: toggleDictation) {
            ZStack {
                Circle()
                    .fill(recordFill)
                    .frame(width: 56, height: 56)
                    .overlay {
                        Circle()
                            .stroke(Color.white.opacity(isListening ? 0.35 : 0), lineWidth: 2)
                    }
                    .shadow(color: recordFill.opacity(isListening ? 0.45 : 0), radius: isListening ? 8 : 0)

                if isFinalizing || (!canStartOrStop && !isListening) {
                    ProgressView()
                        .tint(.white)
                } else {
                    Image(systemName: isListening ? "stop.fill" : "mic.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 56, height: 56)
        }
        .buttonStyle(.plain)
        .disabled(isFinalizing || !canStartOrStop)
        .accessibilityLabel(isListening ? "Stop dictation" : "Start dictation")
        .transaction { $0.animation = nil }
    }

    private var editRow: some View {
        HStack(spacing: 8) {
            Button(action: onSwitchToNativeKeyboard) {
                Image(systemName: "globe")
                    .font(.system(size: 16, weight: .medium))
            }
            .buttonStyle(VoicePadKeyStyle())
            .accessibilityLabel("Switch to native keyboard")

            Button("space") { onInsertText(" ") }
                .buttonStyle(VoicePadKeyStyle(wide: true))
                .frame(maxWidth: .infinity)

            Button(action: onBackspace) {
                Image(systemName: "delete.left")
                    .font(.system(size: 16, weight: .medium))
            }
            .buttonStyle(VoicePadKeyStyle())
            .accessibilityLabel("Backspace")

            Button(action: onReturn) {
                Image(systemName: "return")
                    .font(.system(size: 16, weight: .medium))
            }
            .buttonStyle(VoicePadKeyStyle())
            .accessibilityLabel("Return")
        }
    }

    private var typingVisible: Bool {
        showTyping || !access.hasFullAccess
    }

    private var showTranscriptActions: Bool {
        hasLastTranscript && engine.state != .listening && !typingVisible
    }

    private var transcriptCaption: String {
        if let screenshotLiveTranscript {
            return screenshotLiveTranscript
        }
        let text = liveDisplayText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return trailingTranscript(text) }
        if store.downloadedPacks.isEmpty {
            return "Download a language in the Oakenkey app"
        }
        if isListening { return "Listening for speech" }
        if isFinalizing { return "Finishing transcript" }
        if case .error(let message) = engine.state { return message }
        return "Speak, and the words show up here"
    }

    private var statusLine: String {
        if isListening { return "Listening" }
        if isFinalizing { return "Finishing" }
        if case .error(let message) = engine.state { return message }
        if case .loadingModel = engine.state { return "Loading language" }
        if case .booting = engine.state { return "Starting" }
        if store.downloadedPacks.isEmpty { return "Language needed" }
        return "Tap to speak"
    }

    private var statusColor: Color {
        if isListening { return .red }
        if case .error = engine.state { return .red }
        if store.downloadedPacks.isEmpty { return .orange }
        return .secondary
    }

    private var recordFill: Color {
        if isListening { return .red }
        if isFinalizing || !canStartOrStop { return Color(uiColor: .systemGray) }
        return .blue
    }

    private var meterDisplayLevel: CGFloat {
        if screenshotLiveTranscript != nil { return 0.62 }
        return isListening ? meterLevel : 0.08
    }

    /// Attack immediately and decay over a few frames so the bars rise with
    /// speech and settle when the speaker pauses.
    private func followLevel(_ level: Float) {
        let target = CGFloat(max(0.08, min(1, Double(max(level, 0)))))
        if target >= meterLevel {
            meterLevel = target
        } else {
            meterLevel = meterLevel * 0.48 + target * 0.52
        }
    }

    private func trailingTranscript(_ text: String) -> String {
        let limit = 72
        guard text.count > limit else { return text }
        let start = text.index(text.endIndex, offsetBy: -limit)
        if let space = text[start...].firstIndex(of: " "), space < text.index(before: text.endIndex) {
            return "…" + text[text.index(after: space)...]
        }
        return "…" + text[start...]
    }

    private func enterTyping() {
        if isListening {
            engine.stopDictation()
        }
        showTyping = true
    }

    private func toggleDictation() {
        guard !isFinalizing, canStartOrStop else { return }
        if store.downloadedPacks.isEmpty {
            engine.startDictation(context: dictationContext())
            return
        }
        impact.impactOccurred()
        if isListening {
            engine.stopDictation()
        } else {
            onStartDictation()
            engine.startDictation(context: dictationContext())
        }
    }

    private var screenshotLiveTranscript: String? {
        #if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("-screenshotLiveTranscript") else { return nil }
        return "Hey, how are you doing today?"
        #else
        return nil
        #endif
    }

    private var isListening: Bool {
        screenshotLiveTranscript != nil || engine.state == .listening
    }

    private var isFinalizing: Bool {
        engine.state == .finalizing
    }

    private var canStartOrStop: Bool {
        switch engine.state {
        case .ready, .listening, .error: return true
        case .booting, .loadingModel, .finalizing: return false
        }
    }

    private var liveDisplayText: String {
        // The engine already ran punctuation and cleanup. Doing that again
        // while the meter redraws blocks the keyboard on every audio tick.
        [engine.sessionText, engine.livePartial]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: engine.sessionText.hasSuffix("\n") || engine.livePartial.hasPrefix("\n") ? "" : " ")
    }

    private var availableLanguageCodes: [String] {
        let codes = store.downloadedPacks.flatMap(\.langs)
        return Array(NSOrderedSet(array: codes).compactMap { $0 as? String })
    }

    private var activeLanguageLabel: String {
        if let detected = engine.detectedLanguage, store.selectedLanguage == "auto" {
            return "Auto · \(LanguageCatalog.displayName(forCode: detected))"
        }
        return LanguageCatalog.displayName(forCode: store.selectedLanguage)
    }

}

enum KeyboardChrome {
    static let fill = UIColor { trait in
        if trait.userInterfaceStyle == .dark {
            return UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1)
        }
        return UIColor(red: 0.82, green: 0.84, blue: 0.86, alpha: 1)
    }

    static let keyFill = UIColor { trait in
        if trait.userInterfaceStyle == .dark {
            return UIColor(red: 0.28, green: 0.28, blue: 0.30, alpha: 1)
        }
        return UIColor.white
    }

    static let keyFillEmphasized = UIColor { trait in
        if trait.userInterfaceStyle == .dark {
            return UIColor(red: 0.22, green: 0.22, blue: 0.24, alpha: 1)
        }
        return UIColor(red: 0.68, green: 0.71, blue: 0.75, alpha: 1)
    }
}

private struct VoicePadKeyStyle: ButtonStyle {
    var wide: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .frame(minWidth: wide ? 72 : 40, minHeight: 36)
            .padding(.horizontal, wide ? 10 : 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(uiColor: KeyboardChrome.keyFill))
            )
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

/// Bars whose height follows the current microphone level. Speech makes the
/// whole cluster rise and fall; silence drops it back to a short idle row.
private struct VoiceLevelMeter: View {
    let level: CGFloat
    var active: Bool
    var mirrored: Bool = false

    private let weights: [CGFloat] = [0.42, 0.62, 0.82, 1, 0.88, 0.68, 0.48]

    var body: some View {
        let bars = mirrored ? Array(weights.reversed()) : weights
        HStack(alignment: .center, spacing: 4) {
            ForEach(bars.indices, id: \.self) { index in
                Capsule()
                    .fill(active ? Color.red.opacity(0.94) : Color.primary.opacity(0.22))
                    .frame(width: 5, height: 6 + level * bars[index] * 36)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        .animation(.easeOut(duration: 0.08), value: level)
        .accessibilityHidden(true)
    }
}
