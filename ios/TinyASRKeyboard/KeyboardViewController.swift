import SwiftUI
import UIKit

final class KeyboardViewController: UIInputViewController {
    private let engine = TinyASRWebEngine(store: .shared)
    private let store = ModelStore.shared
    private let history = ClipboardHistory.shared
    private let access = KeyboardAccessState(hasFullAccess: false)
    private let backdrop = UIView()
    private var hostingController: UIHostingController<VoiceKeyboardView>?
    private var lastInsertedText: String = ""
    private var insertedLeadingSpace = false
    private var pendingTranscript: String?
    /// The user threw this dictation away. The engine still sends its last words.
    private var isDiscarding = false
    private var transcriptSyncScheduled = false

    override func viewDidLoad() {
        super.viewDidLoad()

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

        let rootView = VoiceKeyboardView(
            engine: engine,
            store: store,
            access: access,
            history: history,
            onSwitchToNativeKeyboard: { [weak self] in
                self?.advanceToNextInputMode()
            },
            onDismissKeyboard: { [weak self] in
                self?.dismissKeyboard()
            },
            onBackspace: { [weak self] in
                self?.textDocumentProxy.deleteBackward()
            },
            onInsertText: { [weak self] text in
                self?.textDocumentProxy.insertText(text)
            },
            onReturn: { [weak self] in
                self?.textDocumentProxy.insertText("\n")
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
                if self.hasFullAccess {
                    self.engine.mount(in: self.view)
                }
            }
        )

        let host = UIHostingController(rootView: rootView)
        host.sizingOptions = []
        host.safeAreaRegions = []
        let keyboardFill = KeyboardChrome.fill
        host.view.backgroundColor = keyboardFill
        host.view.isOpaque = false
        host.view.clipsToBounds = true
        view.backgroundColor = keyboardFill
        view.isOpaque = true
        view.clipsToBounds = false
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        backdrop.backgroundColor = keyboardFill
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(backdrop)
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            // The system keyboard chrome leaves a short strip above the input
            // view. Paint past our bounds so the host app cannot show through.
            backdrop.topAnchor.constraint(equalTo: view.topAnchor, constant: -28),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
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
        history.reload()
        store.refreshDownloadedPacks()
        paintKeyboardBackground()
        if hasFullAccess {
            engine.mount(in: view)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        refreshAccess()
        paintKeyboardBackground()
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

    private func paintKeyboardBackground() {
        // Inside a system panel the panel is the background.
        let isFullWidth = access.placement == .fullWidth
        let fill = isFullWidth ? KeyboardChrome.fill : .clear
        backdrop.backgroundColor = fill
        hostingController?.view.backgroundColor = fill
        view.backgroundColor = fill
        view.isOpaque = isFullWidth
        view.superview?.backgroundColor = fill
        view.superview?.isOpaque = isFullWidth
        view.superview?.clipsToBounds = false
        view.window?.backgroundColor = fill
        view.window?.isOpaque = isFullWidth
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updatePlacement()
        paintKeyboardBackground()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        paintKeyboardBackground()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        engine.stopDictation()
    }

    private func refreshAccess() {
        access.hasFullAccess = hasFullAccess
    }

    private func replaceCurrentTranscript(_ fullText: String) {
        guard !isDiscarding else { return }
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
