import SwiftUI
import UIKit

final class KeyboardViewController: UIInputViewController {
    private let engine = TinyASRWebEngine(store: .shared)
    private let store = ModelStore.shared
    private var hostingController: UIHostingController<VoiceKeyboardView>?
    private var lastInsertedText: String = ""
    private var heightConstraint: NSLayoutConstraint?

    override func viewDidLoad() {
        super.viewDidLoad()

        engine.onCommittedText = { [weak self] fullText in
            self?.replaceCurrentTranscript(fullText)
        }
        engine.onReplacedText = { [weak self] fullText in
            self?.replaceCurrentTranscript(fullText)
        }
        engine.onFinalizedText = { [weak self] fullText in
            guard let self else { return }
            self.replaceCurrentTranscript(fullText)
            if self.store.autoCopyToClipboard, !fullText.isEmpty {
                UIPasteboard.general.string = fullText
            }
        }

        let rootView = VoiceKeyboardView(
            engine: engine,
            store: store,
            hasFullAccess: { [weak self] in self?.hasFullAccess ?? false },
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
            onCopyLast: { [weak self] in
                guard let self, !self.lastInsertedText.isEmpty else { return false }
                UIPasteboard.general.string = self.lastInsertedText
                return true
            },
            onUndoLast: { [weak self] in
                self?.undoLastInsertion()
            },
            dictationContext: { [weak self] in
                self?.textDocumentProxy.documentContextBeforeInput ?? ""
            },
            onStartDictation: { [weak self] in
                guard let self else { return }
                self.lastInsertedText = ""
                if self.hasFullAccess {
                    self.engine.mount(in: self.view)
                }
            },
            onPreferredHeightChange: { [weak self] height in
                self?.updateKeyboardHeight(height)
            }
        )

        let host = UIHostingController(rootView: rootView)
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let height = view.heightAnchor.constraint(equalToConstant: VoiceKeyboardView.compactHeight)
        heightConstraint = height
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            height,
        ])
        hostingController = host

        // Pre-mount the hidden 2x2 WKWebView (no mic opened until user presses Mic).
        if hasFullAccess {
            engine.mount(in: view)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        store.refreshDownloadedPacks()
        if hasFullAccess {
            engine.mount(in: view)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        engine.stopDictation()
    }

    private func updateKeyboardHeight(_ height: CGFloat) {
        guard heightConstraint?.constant != height else { return }
        heightConstraint?.constant = height
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    private func insertTranscript(_ text: String) {
        let prefix: String
        if let before = textDocumentProxy.documentContextBeforeInput,
           let last = before.last,
           !last.isWhitespace {
            prefix = " "
        } else {
            prefix = ""
        }
        let inserted = prefix + text
        textDocumentProxy.insertText(inserted)
        lastInsertedText += inserted
    }

    private func replaceCurrentTranscript(_ fullText: String) {
        if !lastInsertedText.isEmpty {
            deleteInsertedText()
        }
        insertTranscript(fullText)
    }

    private func undoLastInsertion() {
        guard !lastInsertedText.isEmpty else { return }
        deleteInsertedText()
    }

    private func deleteInsertedText() {
        for _ in lastInsertedText {
            textDocumentProxy.deleteBackward()
        }
        lastInsertedText = ""
    }
}
