import SwiftUI
import UIKit

final class KeyboardViewController: UIInputViewController {
    /// iOS makes a new controller each time the keyboard opens, but keeps the
    /// process. Sharing the engine means only the first opening waits for it.
    private static let sharedEngine = TinyASRWebEngine(store: .shared)
    private var engine: TinyASRWebEngine { Self.sharedEngine }
    private let store = ModelStore.shared
    private let history = ClipboardHistory.shared
    private let access = KeyboardAccessState(hasFullAccess: false)
    private let assistant = TypingAssistant()
    private lazy var target = DocumentTarget(controller: self)
    private var hostingController: UIHostingController<VoiceKeyboardView>?
    private var lastInsertedText: String = ""
    private var insertedLeadingSpace = false
    private var pendingTranscript: String?
    /// The user threw this dictation away. The engine still sends its last words.
    private var isDiscarding = false
    /// The keyboard went away, so its text field may no longer be the one in front.
    private var hasClosed = false
    private var transcriptSyncScheduled = false

    override func viewDidLoad() {
        super.viewDidLoad()

        let rootView = VoiceKeyboardView(
            engine: engine,
            store: store,
            access: access,
            history: history,
            assistant: assistant,
            connectGlobe: { [weak self] button in
                guard let self else { return }
                button.addTarget(self, action: #selector(self.handleInputModeList(from:with:)), for: .allTouchEvents)
            },
            onDismissKeyboard: { [weak self] in
                self?.dismissKeyboard()
            },
            onDelete: { [weak self] unit in
                guard let self else { return }
                self.assistant.delete(unit, in: self.target)
                self.assistant.refresh(self.target)
            },
            onInsertText: { [weak self] text in
                self?.type(text)
            },
            onReturn: { [weak self] in
                self?.type("\n")
            },
            onPickSuggestion: { [weak self] suggestion in
                guard let self else { return }
                self.assistant.pick(suggestion, in: self.target)
                self.assistant.refresh(self.target)
            },
            onSwipe: { [weak self] words in
                guard let self else { return }
                self.assistant.swipe(words, into: self.target)
                self.assistant.refresh(self.target)
            },
            onPasteText: { [weak self] text in
                guard let self else { return }
                self.assistant.reset()
                self.textDocumentProxy.insertText(text)
                // Undo now removes the paste rather than the dictation before it.
                self.lastInsertedText = text
                self.insertedLeadingSpace = false
            },
            onUndoLast: { [weak self] in
                self?.undoLastInsertion()
            },
            onDiscard: { [weak self] in
                guard let self else { return }
                self.undoLastInsertion()
                self.pendingTranscript = nil
                self.isDiscarding = true
            },
            dictationContext: { [weak self] in
                self?.textDocumentProxy.documentContextBeforeInput ?? ""
            },
            onStartDictation: { [weak self] in
                guard let self else { return }
                self.lastInsertedText = ""
                self.insertedLeadingSpace = false
                self.pendingTranscript = nil
                self.isDiscarding = false
                self.hasClosed = false
                self.receiveDictation()
                if self.hasFullAccess {
                    self.engine.mount(in: self.view)
                }
            }
        )

        let host = UIHostingController(rootView: rootView)
        host.sizingOptions = []
        host.safeAreaRegions = []
        // iOS draws the keyboard's own panel behind this view. Painting over it
        // leaves a slab that never matches the strips above and below.
        host.view.backgroundColor = .clear
        host.view.isOpaque = false
        view.backgroundColor = .clear
        view.isOpaque = false
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let height = view.heightAnchor.constraint(equalToConstant: VoiceKeyboardView.height)
        height.priority = .required
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            height,
        ])
        hostingController = host
        refreshAccess()

        // Pre-mount the hidden 2x2 WKWebView (no mic opened until user presses Mic).
        if hasFullAccess {
            engine.mount(in: view)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshAccess()
        store.reloadSettings()
        PersonalDictionary.shared.reload()
        MyDetailsStore.shared.reload()
        assistant.start()
        loadTextReplacements()
        history.reload()
        store.refreshDownloadedPacks()
        if hasFullAccess {
            engine.mount(in: view)
            engine.prepareModel()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        refreshAccess()
        refreshTyping()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        refreshAccess()
        refreshTyping()
    }

    private func updatePlacement() {
        guard let screen = view.window?.screen else { return }
        let placement = KeyboardPlacement(
            keyboardWidth: view.bounds.width,
            screenWidth: screen.bounds.width,
            isPhone: traitCollection.userInterfaceIdiom == .phone,
            needsGlobe: needsInputModeSwitchKey
        )
        if access.placement != placement { access.placement = placement }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updatePlacement()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // The text field behind may change from here on. Late words still reach
        // the history, but are not typed.
        hasClosed = true
        pendingTranscript = nil
        engine.abandonDictation()
    }

    /// The engine is shared by every keyboard iOS opens. Whoever starts a
    /// dictation gets its words, never a keyboard that opened later.
    private func receiveDictation() {
        engine.onCommittedText = { [weak self] fullText in
            self?.replaceCurrentTranscript(fullText)
        }
        engine.onReplacedText = { [weak self] fullText in
            self?.replaceCurrentTranscript(fullText)
        }
        engine.onLiveText = { [weak self] fullText in
            self?.replaceCurrentTranscript(fullText)
        }
        engine.onFinalizedText = { [weak self] fullText in
            guard let self, !self.isDiscarding else { return }
            self.replaceCurrentTranscript(fullText)
            self.history.recordDictation(fullText, alsoCopy: self.store.autoCopyToClipboard)
        }
    }

    /// Does not need Full Access or any permission.
    private func loadTextReplacements() {
        guard store.usesTextReplacements else {
            engine.textReplacements = TextReplacements()
            assistant.replacements = TextReplacements()
            return
        }
        requestSupplementaryLexicon { [weak self] lexicon in
            let pairs = lexicon.entries.map { (shortcut: $0.userInput, phrase: $0.documentText) }
            Task { @MainActor in
                self?.engine.textReplacements = TextReplacements(pairs: pairs)
                self?.assistant.replacements = TextReplacements(pairs: pairs)
            }
        }
    }

    private func type(_ text: String) {
        assistant.type(text, into: target)
        assistant.refresh(target)
    }

    /// Follows what the text field asks for. An email or web address is not prose.
    private func refreshTyping() {
        let proxy = textDocumentProxy
        let isAddress = [.emailAddress, .URL, .webSearch].contains(proxy.keyboardType ?? .default)
        assistant.options = TypingAssistant.Options(
            corrects: store.autocorrects && proxy.autocorrectionType != .no && !isAddress,
            suggests: store.showsSuggestions && proxy.autocorrectionType != .no && !isAddress,
            capitalization: store.autocapitalizes && !isAddress ? proxy.autocapitalizationType ?? .sentences : .none,
            usesFullStopShortcut: store.fullStopShortcut && !isAddress,
            details: store.suggestsDetails && proxy.isSecureTextEntry != true
                ? MyDetailsStore.shared.details.values(for: proxy.textContentType ?? nil, keyboard: proxy.keyboardType ?? .default) : []
        )
        assistant.refresh(target)
    }

    private func refreshAccess() {
        access.hasFullAccess = hasFullAccess
    }

    private func replaceCurrentTranscript(_ fullText: String) {
        guard !isDiscarding, !hasClosed else { return }
        pendingTranscript = fullText
        guard !transcriptSyncScheduled else { return }
        transcriptSyncScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.transcriptSyncScheduled = false
            guard let text = self.pendingTranscript else { return }
            self.pendingTranscript = nil
            self.applyTranscriptDiff(text)
        }
    }

    private func applyTranscriptDiff(_ fullText: String) {
        assistant.reset()
        var target = fullText
        if lastInsertedText.isEmpty {
            if let before = textDocumentProxy.documentContextBeforeInput,
               let last = before.last,
               !last.isWhitespace,
               !fullText.isEmpty {
                insertedLeadingSpace = true
            }
        }
        if insertedLeadingSpace, !target.isEmpty, !target.hasPrefix(" ") {
            target = " " + target
        }

        let shared = lastInsertedText.commonPrefix(with: target)
        let deleteCount = lastInsertedText.count - shared.count
        if deleteCount > 0 {
            for _ in 0..<deleteCount {
                textDocumentProxy.deleteBackward()
            }
        }
        let addition = String(target.dropFirst(shared.count))
        if !addition.isEmpty {
            textDocumentProxy.insertText(addition)
        }
        lastInsertedText = target
    }

    private func undoLastInsertion() {
        guard !lastInsertedText.isEmpty else { return }
        for _ in lastInsertedText {
            textDocumentProxy.deleteBackward()
        }
        lastInsertedText = ""
        insertedLeadingSpace = false
    }
}

/// Looks the proxy up each time, because iOS can swap it while the keyboard is open.
@MainActor
private struct DocumentTarget: TypingTarget {
    weak var controller: UIInputViewController?

    var textBefore: String { controller?.textDocumentProxy.documentContextBeforeInput ?? "" }
    var textAfter: String { controller?.textDocumentProxy.documentContextAfterInput ?? "" }
    var hasText: Bool { controller?.textDocumentProxy.hasText ?? false }
    func insertText(_ text: String) { controller?.textDocumentProxy.insertText(text) }
    func deleteBackward() { controller?.textDocumentProxy.deleteBackward() }
}
