import SwiftUI
import UIKit

/// Where iOS puts the keyboard. On iPhone Duo it sits inside a rounded system
/// panel, and with the phone closed the system globe and mic buttons are drawn
/// over the keyboard's bottom corners. A keyboard cannot ask about the fold, so
/// this is worked out from the space it was given.
enum KeyboardPlacement {
    case fullWidth
    /// In a panel with room for the system buttons beside the keyboard.
    case panel
    /// In a panel with the system buttons over the bottom corners.
    case panelUnderSystemButtons

    /// Space a Duo may need for each system button.
    static let systemButtonWidth: CGFloat = 54

    /// Not every Duo draws those buttons. iOS says so by asking the keyboard for a
    /// globe of its own, and then the corners are free.
    init(keyboardWidth: CGFloat, screenWidth: CGFloat, isPhone: Bool, needsGlobe: Bool) {
        let sideGap = (screenWidth - keyboardWidth) / 2
        if !isPhone || sideGap < 1 {
            self = .fullWidth
        } else {
            self = sideGap < 44 && !needsGlobe ? .panelUnderSystemButtons : .panel
        }
    }
}

/// Full Access can change after the keyboard is on screen. The controller
/// publishes it so the keyboard does not re-read UIKit during every audio tick.
@MainActor
final class KeyboardAccessState: ObservableObject {
    @Published var hasFullAccess: Bool
    @Published var placement: KeyboardPlacement = .fullWidth

    init(hasFullAccess: Bool) {
        self.hasFullAccess = hasFullAccess
    }
}

/// One keyboard with one oak key. Typing and dictation share the same layout and
/// the same height, so the conversation behind never jumps.
struct VoiceKeyboardView: View {
    @ObservedObject var engine: TinyASRWebEngine
    @ObservedObject var store: ModelStore
    @ObservedObject var access: KeyboardAccessState
    @ObservedObject var history: ClipboardHistory
    /// Not `@ObservedObject` here so suggestion updates only re-render the
    /// suggestion strip and never diff the typing keys mid-touch.
    let assistant: TypingAssistant

    let connectGlobe: (UIButton) -> Void
    let onDismissKeyboard: () -> Void
    let onDelete: (DeletionUnit) -> Void
    let onInsertText: (String) -> Void
    let onReturn: () -> Void
    var onPickSuggestion: (TypingAssistant.Suggestion) -> Void = { _ in }
    var onSwipe: ([String]) -> Void = { _ in }
    let onPasteText: (String) -> Void
    let onUndoLast: () -> Void
    /// Removes what was heard so far and ignores the rest of this dictation.
    var onDiscard: (() -> Void)?
    var dictationContext: () -> String = { "" }
    var onStartDictation: () -> Void = {}

    static let height: CGFloat = 276

    @ObservedObject private var microphones = Microphones.shared
    @State private var page: KeyPage = .letters
    @State private var emojiQuery = ""
    @State private var isSearchingEmoji = false
    @State private var showHistory = false
    /// The user asked for dictation. Covers the wait while the engine boots.
    @State private var wantsDictation = false
    @State private var isHandsFree = false
    @State private var canUndo = false
    @State private var notice: String?
    @State private var haptics = OakHaptics()
    @State private var rollover = KeyboardRollover()

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(height: 44 + 8 + KeyboardMetrics.contentHeight, alignment: .top)
                .background(touchCatcher)
            bottomRow
                .background(touchCatcher)
                .padding(.top, KeyboardMetrics.rowGap)
                .padding(.horizontal, access.placement == .panelUnderSystemButtons ? KeyboardPlacement.systemButtonWidth - 6 : 0)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.top, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(Color(uiColor: KeyboardChrome.ink))
        .background { if access.placement == .fullWidth { touchCatcher } }
        .ignoresSafeArea()
        .environment(\.keyTick, KeyTick(haptics))
        .onDisappear {
            showHistory = false
            haptics.stop()
        }
        .onChange(of: access.hasFullAccess) { _, granted in
            if !granted { showHistory = false }
        }
        .onChange(of: engine.state) { old, state in
            switch state {
            case .error(let message):
                wantsDictation = false
                notice = message
                haptics.prepare()
            case .ready where old == .finalizing:
                wantsDictation = false
                canUndo = !engine.sessionText.isEmpty && !wasDiscarded
                // Dictation audio session interrupts Core Haptics; re-warm now.
                haptics.prepare()
            case .ready where old == .listening:
                haptics.prepare()
            default:
                break
            }
        }
        .onChange(of: store.selectedLanguage) { _, _ in engine.prepareModel() }
        .task(id: notice) {
            guard notice != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { notice = nil }
        }
        .task(id: access.hasFullAccess) {
            if access.hasFullAccess { microphones.refresh() }
            // The copied text itself is only read for someone who chose All Apps.
            while !Task.isCancelled, access.hasFullAccess {
                if !isDictating {
                    await history.importQuietly()
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// iOS passes touches on fully clear keyboard pixels to the app behind, which
    /// would lose taps beside an icon or between keys. On iPhone Duo the corners
    /// stay clear, because the system buttons are there.
    private var touchCatcher: some View {
        Color(uiColor: KeyboardChrome.previewPanel).opacity(0.02)
            .padding(.vertical, -KeyboardMetrics.rowGap / 2)
    }

    // MARK: - Above the bottom row

    @ViewBuilder
    private var content: some View {
        if isDictating {
            VStack(spacing: 8) {
                dictationStrip
                liveWords
            }
        } else if showHistory {
            ClipboardHistoryView(
                history: history,
                onPick: { item in
                    showHistory = false
                    paste(item.text)
                },
                onClose: { showHistory = false }
            )
        } else if page == .emoji {
            EmojiKeysView(
                query: $emojiQuery,
                isSearching: $isSearchingEmoji,
                onInsertText: {
                    rollover.willPressKey()
                    type($0)
                },
                onDelete: {
                    rollover.willPressKey()
                    delete($0)
                }
            )
        } else {
            VStack(spacing: 8) {
                TypingStripView(
                    assistant: assistant,
                    hasFullAccess: access.hasFullAccess,
                    notice: notice,
                    canUndo: canUndo,
                    languageMenu: { languageMenu },
                    onPickSuggestion: { suggestion in
                        rollover.willPressKey()
                        canUndo = false
                        onPickSuggestion(suggestion)
                    },
                    onShowHistory: openHistory,
                    onUndoLast: {
                        canUndo = false
                        onUndoLast()
                    },
                    onStartDictation: { startDictation(handsFree: true) },
                    onDismissKeyboard: onDismissKeyboard
                )
                TypingKeysView(
                    page: $page,
                    assistant: assistant,
                    rollover: rollover,
                    onInsertText: type,
                    onDelete: delete,
                    swipes: store.swipesToType,
                    onSwipe: { words in
                        rollover.willPressKey()
                        canUndo = false
                        onSwipe(words)
                    }
                )
            }
        }
    }

    private var languageMenu: some View {
        Menu {
            Picker(selection: $store.dictationStyle) {
                ForEach(DictationStyle.allCases) { style in
                    Text(style.name)
                    Text(style.summary)
                }
            } label: {
                Label("Style", systemImage: "textformat")
                Text(store.dictationStyle.name)
            }
            .pickerStyle(.menu)
            Picker(selection: $store.microphone) {
                MicrophoneChoices(microphones: microphones, chosen: store.microphone)
            } label: {
                Label("Microphone", systemImage: "mic")
                Text(store.microphone?.name ?? "Automatic")
            }
            .pickerStyle(.menu)
            Divider()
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
                        if store.selectedLanguage == code {
                            Label(LanguageCatalog.displayName(forCode: code), systemImage: "checkmark")
                        } else {
                            Text(LanguageCatalog.displayName(forCode: code))
                        }
                    }
                }
            }
        } label: {
            Text(store.selectedLanguage == "auto" ? "Auto" : store.selectedLanguage.uppercased())
                .font(.system(size: 15, weight: .semibold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .foregroundStyle(Color(uiColor: KeyboardChrome.ink))
        .accessibilityLabel("Dictation language and style, \(LanguageCatalog.displayName(forCode: store.selectedLanguage)), \(store.dictationStyle.name)")
    }

    private var dictationStrip: some View {
        HStack(spacing: 6) {
            if onDiscard != nil, !isFinalizing {
                Button(action: discard) { Image(systemName: "xmark") }
                    .buttonStyle(StripButtonStyle())
                    .accessibilityLabel("Discard dictation")
            }
            Text(dictationStatus)
                .font(.system(size: 14.5))
                .foregroundStyle(Color(uiColor: KeyboardChrome.inkSecondary))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.leading, 8)
            Spacer(minLength: 0)
            if !isHandsFree, !isFinalizing {
                Label("Slide up to lock", systemImage: "lock.open")
                    .font(.system(size: 14, weight: .medium))
                    .fixedSize()
                    .padding(.trailing, 6)
            }
        }
        .frame(height: 44)
    }

    private var liveWords: some View {
        // Settled words are solid. The phrase still being heard is fainter, and
        // turns solid the moment dictation stops.
        let settled = trailing(engine.sessionText, limit: max(40, 150 - engine.livePartial.count))
        let partial = trailing(engine.livePartial, limit: 150)
        let gap = settled.isEmpty || partial.isEmpty || settled.hasSuffix("\n") ? "" : " "
        return (Text(settled + gap) + Text(partial).foregroundColor(
            Color(uiColor: KeyboardChrome.ink).opacity(isFinalizing ? 1 : 0.7)
        ))
        .font(.system(size: 24, weight: .medium))
        .lineSpacing(1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(.horizontal, 10)
        .frame(height: KeyboardMetrics.contentHeight)
        .clipped()
        .accessibilityLabel("Live transcript")
        .accessibilityValue(settled + gap + partial)
    }

    // MARK: - Bottom row

    private var bottomRow: some View {
        HStack(spacing: KeyboardMetrics.keyGap) {
            if !isDictating {
                BottomKeyButton(
                    width: sideKeyWidth,
                    height: OakKey.height,
                    rollover: rollover,
                    accessibilityLabel: page == .letters && !showHistory ? "Numbers" : "Letters",
                    action: {
                        if showHistory {
                            showHistory = false
                            page = .letters
                        } else {
                            page = page == .letters ? .numbers : .letters
                        }
                        isSearchingEmoji = false
                        emojiQuery = ""
                    }
                ) {
                    Text(page == .letters && !showHistory ? "123" : "ABC")
                }

                // Beside 123, where the Apple keyboard has it. It stays there while
                // emoji are open, so the oak key never moves.
                BottomKeyButton(
                    width: sideKeyWidth,
                    height: OakKey.height,
                    rollover: rollover,
                    accessibilityLabel: "Emoji",
                    action: {
                        page = page == .emoji && !showHistory ? .letters : .emoji
                        showHistory = false
                        isSearchingEmoji = false
                        emojiQuery = ""
                    }
                ) {
                    Image(systemName: page == .emoji && !showHistory ? "face.smiling.inverse" : "face.smiling")
                        .font(.system(size: 20))
                }
            }

            // With the system globe right beside it, a second one only takes room.
            if access.placement != .panelUnderSystemButtons {
                GlobeKey(width: sideKeyWidth, connect: connectGlobe)
                    .accessibilityAction(named: "Hide keyboard", onDismissKeyboard)
            }

            OakKey(
                mode: oakMode,
                isMicOpen: engine.state == .listening,
                level: CGFloat(engine.audioLevel),
                haptics: haptics,
                rollover: rollover,
                onSpace: {
                    if page == .emoji, isSearchingEmoji, !showHistory {
                        emojiQuery.append(" ")
                    } else {
                        canUndo = false
                        onInsertText(" ")
                        // Numbers and symbols are a detour, as on the system keyboard.
                        if page == .numbers || page == .symbols { page = .letters }
                    }
                },
                onTalk: { startDictation(handsFree: false) },
                onLetGo: stopDictation,
                onKeepListening: { isHandsFree = true },
                onStop: stopDictation
            )

            if !isDictating {
                BottomKeyButton(
                    width: sideKeyWidth + 10,
                    height: OakKey.height,
                    rollover: rollover,
                    accessibilityLabel: "Return",
                    action: {
                        canUndo = false
                        onReturn()
                    }
                ) {
                    Image(systemName: "return")
                }
            }
        }
    }

    private var sideKeyWidth: CGFloat { UIDevice.current.userInterfaceIdiom == .pad ? 52 : 42 }

    private var oakMode: OakKey.Mode {
        if !access.hasFullAccess { return .spaceOnly }
        if isFinalizing { return .finishing }
        guard isDictating else { return .ready }
        return isHandsFree ? .handsFree : .held
    }

    // MARK: - Typing

    private func type(_ text: String) {
        canUndo = false
        onInsertText(text)
        if text == "'", page == .numbers || page == .symbols { page = .letters }
    }

    private func delete(_ unit: DeletionUnit) {
        canUndo = false
        onDelete(unit)
    }

    // MARK: - Paste

    private func openHistory() {
        haptics.play(.key)
        guard !history.isLocked else {
            notice = "Unlock your iPhone to see history"
            return
        }
        history.reload()
        showHistory = true
        // Reading a new copy can make iOS ask for permission, which blocks this
        // thread. Let the history appear first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            history.importNewCopy()
        }
    }

    private func paste(_ text: String) {
        notice = nil
        onPasteText(text)
        canUndo = true
    }

    // MARK: - Dictation

    @State private var wasDiscarded = false

    private func startDictation(handsFree: Bool) {
        guard !isDictating else { return }
        notice = nil
        canUndo = false
        wasDiscarded = false
        showHistory = false
        page = .letters
        isHandsFree = handsFree
        guard !store.downloadedPacks.isEmpty else {
            notice = "Download a language in the Oakenkey app first."
            return
        }
        wantsDictation = true
        onStartDictation()
        engine.startDictation(context: dictationContext())
    }

    private func stopDictation() {
        wantsDictation = false
        engine.stopDictation()
    }

    private func discard() {
        wasDiscarded = true
        onDiscard?()
        stopDictation()
    }

    private var isFinalizing: Bool { engine.state == .finalizing }

    private var isDictating: Bool {
        switch engine.state {
        case .listening, .loadingModel, .finalizing: return true
        case .booting: return wantsDictation
        case .ready, .error: return false
        }
    }

    private var dictationStatus: String {
        switch engine.state {
        case .finalizing: return "Finishing"
        case .loadingModel, .booting: return "Getting ready"
        default: return "Listening on this \(UIDevice.current.model)"
        }
    }

    private func trailing(_ text: String, limit: Int) -> String {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text.count > limit else { return text }
        let tail = text.suffix(limit)
        guard let space = tail.firstIndex(of: " ") else { return "…" + tail }
        return "…" + tail[tail.index(after: space)...]
    }

    private var availableLanguageCodes: [String] {
        let codes = store.downloadedPacks.flatMap(\.langs)
        return Array(NSOrderedSet(array: codes).compactMap { $0 as? String })
    }
}

/// Isolated observer for `assistant.suggestions` so updating suggestions after
/// a keystroke never re-evaluates `TypingKeysView` or `OakKey`.
private struct TypingStripView<LanguageMenu: View>: View {
    @ObservedObject var assistant: TypingAssistant
    let hasFullAccess: Bool
    let notice: String?
    let canUndo: Bool
    @ViewBuilder let languageMenu: () -> LanguageMenu
    let onPickSuggestion: (TypingAssistant.Suggestion) -> Void
    let onShowHistory: () -> Void
    let onUndoLast: () -> Void
    let onStartDictation: () -> Void
    let onDismissKeyboard: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            if hasFullAccess {
                Button(action: onShowHistory) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 17))
                }
                .buttonStyle(StripButtonStyle())
                .accessibilityLabel("Clipboard history")
            }

            if !hasFullAccess, !assistant.suggestions.isEmpty {
                SuggestionBar(suggestions: assistant.suggestions, onPick: onPickSuggestion)
            } else if !hasFullAccess {
                message("Dictation and clipboard need Allow Full Access in Settings.", symbol: "lock")
            } else if let notice {
                message(notice, symbol: "exclamationmark.circle")
            } else if !assistant.suggestions.isEmpty {
                SuggestionBar(suggestions: assistant.suggestions, onPick: onPickSuggestion)
            } else {
                if canUndo {
                    Button(action: onUndoLast) {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .buttonStyle(StripButtonStyle())
                    .accessibilityLabel("Undo last insertion")
                }
                Spacer(minLength: 0)
                languageMenu()
            }

            if hasFullAccess {
                Button(action: onStartDictation) {
                    Image(systemName: "mic.fill").font(.system(size: 18))
                }
                .buttonStyle(StripButtonStyle())
                .accessibilityLabel("Start dictation")
            }
        }
        .frame(height: 44)
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 24).onEnded { value in
                if value.translation.height > 30, abs(value.translation.width) < value.translation.height {
                    onDismissKeyboard()
                }
            }
        )
    }

    private func message(_ text: String, symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
            Text(text)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 6)
    }
}

/// Multi-touch UIKit-backed bottom-row key (123/ABC, Emoji, Return) with instant
/// haptic on touch-down, rollover commit, and generous drift tolerance.
private struct BottomKeyButton<Label: View>: View {
    let width: CGFloat
    let height: CGFloat
    let rollover: KeyboardRollover
    let accessibilityLabel: String
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    @State private var isPressed = false
    @Environment(\.keyTick) private var keyTick

    var body: some View {
        label()
            .modifier(KeyFace(kind: .function, width: width, height: height, isPressed: isPressed, playsTick: false))
            .accessibilityHidden(true)
            .overlay {
                BottomKeyTouchArea(
                    accessibilityLabel: accessibilityLabel,
                    rollover: rollover,
                    isPressed: $isPressed,
                    onTick: { keyTick() },
                    onAction: action
                )
            }
    }
}

private struct BottomKeyTouchArea: UIViewRepresentable {
    let accessibilityLabel: String
    let rollover: KeyboardRollover
    @Binding var isPressed: Bool
    let onTick: @MainActor () -> Void
    let onAction: () -> Void

    func makeUIView(context: Context) -> BottomKeyTouchView {
        let view = BottomKeyTouchView()
        apply(to: view)
        return view
    }

    func updateUIView(_ view: BottomKeyTouchView, context: Context) {
        apply(to: view)
    }

    private func apply(to view: BottomKeyTouchView) {
        view.accessibilityLabel = accessibilityLabel
        view.onPressedChange = { isPressed = $0 }
        view.onTick = onTick
        view.onAction = onAction
        view.connectRollover(rollover)
    }
}

@MainActor
private final class BottomKeyTouchView: UIView {
    var onPressedChange: (Bool) -> Void = { _ in }
    var onTick: @MainActor () -> Void = {}
    var onAction: () -> Void = {}

    private weak var rollover: KeyboardRollover?
    private var activeTouch: UITouch?
    private var committedByRollover = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isMultipleTouchEnabled = true
        isExclusiveTouch = false
        isAccessibilityElement = true
        accessibilityTraits = [.button, .keyboardKey]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityActivate() -> Bool {
        rollover?.willPressKey(from: self)
        onTick()
        onAction()
        return true
    }

    func connectRollover(_ newRollover: KeyboardRollover) {
        guard rollover !== newRollover else { return }
        rollover?.unregister(owner: self)
        rollover = newRollover
        newRollover.register(owner: self) { [weak self] in
            self?.commitPending()
        }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            activeTouch = nil
            committedByRollover = false
            onPressedChange(false)
            rollover?.unregister(owner: self)
        } else if let rollover {
            rollover.register(owner: self) { [weak self] in
                self?.commitPending()
            }
        }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.inset(by: UIEdgeInsets(top: -5.5, left: -4, bottom: -6, right: -4)).contains(point)
    }

    private func commitPending() {
        guard activeTouch != nil, !committedByRollover else { return }
        committedByRollover = true
        onPressedChange(false)
        onAction()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard activeTouch == nil, let touch = touches.first else { return }
        activeTouch = touch
        committedByRollover = false
        rollover?.willPressKey(from: self)
        onTick()
        onPressedChange(true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let activeTouch, touches.contains(activeTouch) else { return }
        let point = activeTouch.location(in: self)
        let alreadyCommitted = committedByRollover
        self.activeTouch = nil
        committedByRollover = false
        onPressedChange(false)
        // Generous slip tolerance so a slightly drifting fast tap never drops.
        if !alreadyCommitted, bounds.insetBy(dx: -20, dy: -20).contains(point) {
            onAction()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let activeTouch, touches.contains(activeTouch) else { return }
        self.activeTouch = nil
        committedByRollover = false
        onPressedChange(false)
    }
}

/// The rows of a microphone picker, in the keyboard and in the app.
struct MicrophoneChoices: View {
    @ObservedObject var microphones: Microphones
    let chosen: Microphone?

    var body: some View {
        Text("Automatic").tag(Microphone?.none)
        ForEach(microphones.choices(including: chosen)) { microphone in
            Text(microphones.isConnected(microphone) ? microphone.name : "\(microphone.name) (not connected)")
                .tag(Microphone?.some(microphone))
        }
    }
}

/// Plain 44-point control for the row above the letters.
struct StripButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(Color(uiColor: KeyboardChrome.ink))
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}
