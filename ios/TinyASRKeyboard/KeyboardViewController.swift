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
            connectGlobe: { [weak self] button in
                guard let self else { return }
                button.addTarget(self, action: #selector(self.handleInputModeList(from:with:)), for: .allTouchEvents)
            },
            onDismissKeyboard: { [weak self] in
                self?.dismissKeyboard()
            },
            onDelete: { [weak self] unit in
                guard let proxy = self?.textDocumentProxy else { return }
                for _ in 0..<unit.count(before: proxy.documentContextBeforeInput ?? "") {
                    proxy.deleteBackward()
                }
            },
            onInsertText: { [weak self] text in
                self?.type(text)
            },
            onReturn: { [weak self] in
                self?.type("\n")
            },
            onPasteText: { [weak self] text in
                guard let self else { return }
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
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        refreshAccess()
    }

    private func updatePlacement() {
        guard let screen = view.window?.screen else { return }
        let placement = KeyboardPlacement(
            keyboardWidth: view.bounds.width,
            screenWidth: screen.bounds.width,
            isPhone: traitCollection.userInterfaceIdiom == .phone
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
        requestSupplementaryLexicon { [weak self] lexicon in
            let pairs = lexicon.entries.map { (shortcut: $0.userInput, phrase: $0.documentText) }
            Task { @MainActor in self?.engine.textReplacements = TextReplacements(pairs: pairs) }
        }
    }

    /// Ending a word swaps it for its text replacement, as the system keyboard does.
    private func type(_ text: String) {
        if text.count == 1, let end = text.first, end.isWhitespace || ".,?!;:)".contains(end),
           let found = engine.textReplacements.expansion(before: textDocumentProxy.documentContextBeforeInput ?? "") {
            for _ in found.shortcut { textDocumentProxy.deleteBackward() }
            textDocumentProxy.insertText(found.phrase)
        }
        textDocumentProxy.insertText(text)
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
