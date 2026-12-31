import SwiftUI
import UIKit

/// Minimalist, 100% native iOS voice keyboard view.
/// Zero custom backgrounds or fake glass—inherits the system keyboard surface, SF Symbols,
/// dynamic light/dark appearance, and native button styles.
struct VoiceKeyboardView: View {
    @ObservedObject var engine: TinyASRWebEngine
    @ObservedObject var store: ModelStore

    let hasFullAccess: () -> Bool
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

    @State private var isPressed = false
    @State private var pressStartDate: Date?
    @State private var didCopy = false
    @State private var hasLastTranscript = false
    @State private var caretOn = true
    @State private var waveform: [CGFloat] = Array(repeating: 0.12, count: 32)
    @State private var showTyping = false

    private let impact = UIImpactFeedbackGenerator(style: .medium)
    private let transcriptEndID = "tinyasr-transcript-end"

    var body: some View {
        VStack(spacing: 0) {
            // Top bar: Language picker + contextual Copy / Undo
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

                Spacer()

                Button(showTyping ? "Dictate" : "Type") {
                    if showTyping, hasFullAccess() {
                        showTyping = false
                    } else {
                        showTyping = true
                    }
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .disabled(!hasFullAccess() && showTyping)

                if hasLastTranscript && engine.state != .listening {
                    Button {
                        if onCopyLast() {
                            didCopy = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { didCopy = false }
                        }
                    } label: {
                        Label(didCopy ? "Copied" : "Copy", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                            .font(.footnote.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)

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
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)

            Spacer(minLength: 6)

            if showTyping || !hasFullAccess() {
                TypingKeysView(
                    onInsertText: onInsertText,
                    onBackspace: onBackspace,
                    onReturn: onReturn
                )
                if !hasFullAccess() {
                    Text("Typing works without Full Access. Dictation needs Allow Full Access.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.top, 6)
                }
            } else {
                // Live transcript streams in, wraps fully, and scrolls once it outgrows the pad.
                VStack(alignment: .leading, spacing: 8) {
                    if isFinalizing {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Transcribing…")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }

                    if !liveDisplayText.isEmpty {
                        ScrollViewReader { proxy in
                            ViewThatFits(in: .vertical) {
                                liveTranscriptText
                                    .font(.body)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(transcriptEndID)
                                ScrollView(.vertical, showsIndicators: true) {
                                    liveTranscriptText
                                        .font(.body)
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .id(transcriptEndID)
                                }
                            }
                            .frame(maxHeight: 148)
                            .onChange(of: liveDisplayText) { _, _ in
                                withAnimation(.easeOut(duration: 0.12)) {
                                    proxy.scrollTo(transcriptEndID, anchor: .bottom)
                                }
                            }
                        }
                    } else if !isFinalizing {
                        Text(statusText)
                            .font(.footnote)
                            .foregroundStyle(statusColor)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }

                    if isListening {
                        ListeningWaveform(samples: waveform)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 20)
                .frame(minHeight: 22)
            }

            Spacer(minLength: 8)

            // Center Mic Control: Long-press to hold-to-talk, or quick tap to toggle
            if !(showTyping || !hasFullAccess()) {
                ZStack {
                    Circle()
                        .fill(isListening ? Color.red : (isFinalizing ? Color.secondary : Color.accentColor))
                        .frame(width: 72, height: 72)
                        .scaleEffect(isListening ? 1.0 + CGFloat(engine.audioLevel) * 0.14 : (isPressed ? 0.94 : 1.0))
                        .animation(.easeOut(duration: 0.12), value: engine.audioLevel)
                        .animation(.spring(response: 0.22, dampingFraction: 0.7), value: isListening)

                    if isFinalizing {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: isListening ? "stop.fill" : "mic.fill")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .contentShape(Circle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            guard !isPressed, !isFinalizing, canStartOrStop else { return }
                            isPressed = true
                            pressStartDate = Date()
                            impact.impactOccurred()
                            if isListening {
                                engine.stopDictation()
                            } else {
                                hasLastTranscript = true
                                onStartDictation()
                                engine.startDictation(context: dictationContext())
                            }
                        }
                        .onEnded { _ in
                            isPressed = false
                            let held = Date().timeIntervalSince(pressStartDate ?? Date())
                            // Long-press (>0.25s) releases to stop; short tap stays recording hands-free.
                            if held > 0.25 && isListening {
                                impact.impactOccurred()
                                engine.stopDictation()
                            }
                        }
                )
                .accessibilityLabel(isListening ? "Stop dictation" : "Hold or tap to dictate")
            }

            Spacer(minLength: 8)

            // Bottom utility bar: switch keyboard, hide keyboard, backspace
            HStack {
                Button {
                    onSwitchToNativeKeyboard()
                } label: {
                    Image(systemName: "keyboard")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 44, height: 36)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.roundedRectangle(radius: 10))
                .accessibilityLabel("Switch to native keyboard")

                Button {
                    onDismissKeyboard()
                } label: {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 44, height: 36)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.roundedRectangle(radius: 10))
                .accessibilityLabel("Hide keyboard")

                Spacer()

                Button {
                    onBackspace()
                } label: {
                    Image(systemName: "delete.left")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 44, height: 36)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.roundedRectangle(radius: 10))
                .accessibilityLabel("Backspace")
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if !hasFullAccess() { showTyping = true }
            onPreferredHeightChange(preferredKeyboardHeight)
        }
        .onChange(of: preferredKeyboardHeight) { _, height in
            onPreferredHeightChange(height)
        }
        .onChange(of: showTyping) { _, _ in
            onPreferredHeightChange(preferredKeyboardHeight)
        }
        .onChange(of: engine.audioLevel) { _, level in
            guard isListening else { return }
            waveform.removeFirst()
            waveform.append(CGFloat(max(0.08, min(1, level))))
        }
        .onAppear {
            if screenshotLiveTranscript != nil {
                waveform = [0.18, 0.42, 0.76, 0.54, 0.88, 0.33, 0.61, 0.95, 0.47, 0.28, 0.70, 0.84, 0.39, 0.58, 0.91, 0.36, 0.64, 0.80, 0.25, 0.52, 0.73, 0.41, 0.86, 0.31, 0.67, 0.49, 0.78, 0.22, 0.57, 0.83, 0.35, 0.60]
            }
        }
        .onChange(of: isListening) { _, listening in
            if !listening {
                waveform = Array(repeating: 0.12, count: waveform.count)
            }
        }
        .task(id: isListening) {
            guard isListening else { return }
            while !Task.isCancelled && isListening {
                caretOn.toggle()
                try? await Task.sleep(for: .milliseconds(530))
            }
            caretOn = true
        }
    }

    static let compactHeight: CGFloat = 244
    static let expandedHeight: CGFloat = 360
    static let typingHeight: CGFloat = 312

    private var preferredKeyboardHeight: CGFloat {
        if showTyping || !hasFullAccess() {
            return Self.typingHeight
        }
        if isListening || isFinalizing || !liveDisplayText.isEmpty {
            return Self.expandedHeight
        }
        return Self.compactHeight
    }

    private var screenshotLiveTranscript: String? {
        #if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("-screenshotLiveTranscript") else { return nil }
        return "Hold the mic and keep talking. The whole sentence stays on screen while you speak, then the transcript is inserted into the current text field."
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
        if let screenshotLiveTranscript { return screenshotLiveTranscript }
        return SpokenPunctuation.apply(
            [engine.sessionText, engine.livePartial]
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: engine.sessionText.hasSuffix("\n") || engine.livePartial.hasPrefix("\n") ? "" : " ")
        )
    }

    private var liveTranscriptText: Text {
        if let screenshotLiveTranscript {
            return Text(screenshotLiveTranscript).foregroundColor(.primary)
                + Text(caretOn ? " |" : "  ").foregroundColor(.accentColor)
        }
        let committed = SpokenPunctuation.apply(engine.sessionText.trimmingCharacters(in: .whitespacesAndNewlines))
        let partial = SpokenPunctuation.apply(engine.livePartial.trimmingCharacters(in: .whitespacesAndNewlines))
        var text = Text("")
        if !committed.isEmpty {
            text = Text(committed).foregroundColor(.primary)
            if !partial.isEmpty {
                text = text + Text(engine.sessionText.hasSuffix("\n") || engine.livePartial.hasPrefix("\n") ? "" : " ")
            }
        }
        if !partial.isEmpty {
            text = text + Text(partial).foregroundColor(.accentColor)
        }
        if isListening {
            text = text + Text(caretOn ? " |" : "  ").foregroundColor(.accentColor)
        }
        return text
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

    private var statusText: String {
        if !hasFullAccess() {
            return "Enable Allow Full Access in Keyboard Settings"
        }
        if store.downloadedPacks.isEmpty {
            return "Download a language in the Oakenkey app"
        }
        switch engine.state {
        case .booting: return "Starting Oakenkey…"
        case .ready: return "Hold mic to speak"
        case .loadingModel(let name): return "Loading \(name)…"
        case .listening: return "Listening…"
        case .finalizing: return "Finalizing…"
        case .error(let msg): return msg
        }
    }

    private var statusColor: Color {
        if case .error = engine.state { return .red }
        if isListening { return .red }
        return .secondary
    }
}

private struct ListeningWaveform: View {
    let samples: [CGFloat]

    var body: some View {
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(samples.indices, id: \.self) { index in
                Capsule()
                    .fill(Color.accentColor.opacity(0.9))
                    .frame(width: 2.5, height: max(3, samples[index] * 22))
            }
        }
        .frame(height: 22)
        .animation(.easeOut(duration: 0.08), value: samples)
        .accessibilityHidden(true)
    }
}
