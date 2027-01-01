import SwiftUI
import UIKit

final class KeyboardViewController: UIInputViewController {
    private let engine = TinyASRWebEngine(store: .shared)
    private let store = ModelStore.shared
    private let access = KeyboardAccessState(hasFullAccess: false)
    private var hostingController: UIHostingController<VoiceKeyboardView>?
    private var lastInsertedText: String = ""
    private var insertedLeadingSpace = false
    private var pendingTranscript: String?
    private var transcriptSyncScheduled = false
    private var heightConstraint: NSLayoutConstraint?
    private var currentKeyboardHeight: CGFloat = VoiceKeyboardView.compactHeight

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
            guard let self else { return }
            self.replaceCurrentTranscript(fullText)
            if self.store.autoCopyToClipboard, !fullText.isEmpty {
                UIPasteboard.general.string = fullText
            }
        }

        let rootView = VoiceKeyboardView(
            engine: engine,
            store: store,
            access: access,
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
                self.insertedLeadingSpace = false
                self.pendingTranscript = nil
                if self.hasFullAccess {
                    self.engine.mount(in: self.view)
                }
            },
            onPreferredHeightChange: { [weak self] height in
                self?.updateKeyboardHeight(height)
            }
        )

        let host = UIHostingController(rootView: rootView)
        host.sizingOptions = []
        host.safeAreaRegions = []
        let keyboardFill = Self.keyboardFillColor
        host.view.backgroundColor = keyboardFill
        host.view.isOpaque = true
        host.view.clipsToBounds = true
        view.backgroundColor = keyboardFill
        view.isOpaque = true
        view.clipsToBounds = false
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        let backdrop = UIView()
        backdrop.backgroundColor = keyboardFill
        backdrop.isOpaque = true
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

        let height = view.heightAnchor.constraint(equalToConstant: VoiceKeyboardView.compactHeight)
        height.priority = .required
        heightConstraint = height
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
        store.refreshDownloadedPacks()
        paintOpaqueKeyboardBackground()
        updateKeyboardHeight(currentKeyboardHeight)
        if hasFullAccess {
            engine.mount(in: view)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        refreshAccess()
        paintOpaqueKeyboardBackground()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        refreshAccess()
    }

    private func paintOpaqueKeyboardBackground() {
        let fill = Self.keyboardFillColor
        view.backgroundColor = fill
        view.isOpaque = true
        view.superview?.backgroundColor = fill
        view.superview?.isOpaque = true
        view.superview?.clipsToBounds = false
        view.window?.backgroundColor = fill
        view.window?.isOpaque = true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        paintOpaqueKeyboardBackground()
        if abs(view.bounds.height - currentKeyboardHeight) > 0.5 {
            updateKeyboardHeight(currentKeyboardHeight)
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        paintOpaqueKeyboardBackground()
        hostingController?.view.backgroundColor = Self.keyboardFillColor
    }

    private static var keyboardFillColor: UIColor {
        UIColor { trait in
            if trait.userInterfaceStyle == .dark {
                return UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1)
            }
            return UIColor(red: 0.82, green: 0.84, blue: 0.86, alpha: 1)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        engine.stopDictation()
    }

    private func refreshAccess() {
        access.hasFullAccess = hasFullAccess
    }

    private func updateKeyboardHeight(_ height: CGFloat) {
        currentKeyboardHeight = height
        guard let heightConstraint, heightConstraint.constant != height else { return }
        heightConstraint.constant = height
        view.setNeedsLayout()
        hostingController?.view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    private func replaceCurrentTranscript(_ fullText: String) {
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
