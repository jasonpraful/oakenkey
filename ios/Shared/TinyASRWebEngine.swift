import AVFoundation
import Foundation
import OSLog
import UIKit
import WebKit

private let engineLog = Logger(subsystem: "com.jasonpraful.oakenkey", category: "engine")

/// Zero-cold-start TinyASR engine running inside a hidden 2x2 WKWebView.
///
/// Microphone audio is captured as raw 16 kHz PCM, matching Telegram's TinyASR
/// demo. The session uses Silero VAD, tinypar, punctuation, timestamps, and
/// end-of-turn internally. Auto-Detect runs tinylid on VAD speech, including
/// inside a single multilingual pack such as en-ru-uk.
@MainActor
final class TinyASRWebEngine: NSObject, ObservableObject {
    enum State: Equatable {
        case booting
        case ready
        case loadingModel(String)
        case listening
        case finalizing
        case error(String)
    }

    @Published private(set) var state: State = .booting
    @Published private(set) var livePartial: String = ""
    @Published private(set) var sessionText: String = ""
    @Published private(set) var audioLevel: Float = 0
    @Published private(set) var loadedPackID: String?
    @Published private(set) var detectedLanguage: String?

    var onCommittedText: ((String) -> Void)?
    var onReplacedText: ((String) -> Void)?
    var onFinalizedText: ((String) -> Void)?
    var onLiveText: ((String) -> Void)?

    /// Only a keyboard can read these from iOS, so it hands them over.
    var textReplacements = TextReplacements()

    private var webView: WKWebView?
    private var isPageLoaded = false
    private var isEngineReady = false
    private let store: ModelStore
    private var pendingStartAfterLoad = false
    /// Start and stop run in order. Opening the audio session happens off the main
    /// thread, and a quick tap can ask to stop before it is done.
    private var startTask: Task<Void, Never>?
    private var pendingContext: String = ""
    private var stopGeneration = 0
    /// Numbers each dictation. The page sends it back, so a late message from an
    /// old dictation is never taken for the current one.
    private var session = 0
    /// The keyboard closed on this dictation. Its words must not be shown or typed
    /// in the next place a keyboard opens.
    private var isAbandoned = false
    private var lastEngineMessageAt = Date.distantPast
    private var debugWavFed = false
    private var lastLevelAt = Date.distantPast
    private var levelDecayTask: Task<Void, Never>?

    init(store: ModelStore = .shared) {
        self.store = store
        super.init()
    }

    func mount(in hostView: UIView) {
        if let webView {
            // The keyboard gets a new view each time it opens. Bring the running
            // engine along, because starting one takes more than a second.
            if webView.superview !== hostView { hostView.addSubview(webView) }
            return
        }

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(WeakScriptHandler(self), name: "tinyasr")
        engineLog.info("Mounting TinyASR WKWebView engine")

        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: config)
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.isUserInteractionEnabled = false
        wv.alpha = 0.02
        hostView.addSubview(wv)
        self.webView = wv

        // Load on a secure origin so navigator.mediaDevices.getUserMedia is permitted.
        wv.loadHTMLString(Self.engineHTML, baseURL: URL(string: "https://keyboard.oakenkey.local/"))
    }

    func unmount() {
        stopDictation()
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "tinyasr")
        webView?.removeFromSuperview()
        webView = nil
        isPageLoaded = false
        isEngineReady = false
    }

    func startDictation(context: String = "") {
        pendingContext = context
        guard let resolved = store.resolvedPackAndLanguage() else {
            state = .error("Download a language pack in the Oakenkey app first.")
            return
        }

        // The engine may still be booting. The microphone opens anyway, and what
        // it hears waits for the recognizer.
        if !isPageLoaded {
            pendingStartAfterLoad = true
            state = .booting
            return
        }

        session += 1
        isAbandoned = false
        livePartial = ""
        sessionText = ""
        publishLevel(0)
        detectedLanguage = nil

        let downloadedMap = Dictionary(
            uniqueKeysWithValues: store.downloadedPacks.flatMap { pack in
                pack.langs.map { ($0, pack.file) }
            }
        )
        var payload: [String: Any] = [
            "file": resolved.pack.file,
            "packID": resolved.pack.id,
            "lang": resolved.lang,
            "autoDetect": store.autoDetectEnabled && store.selectedLanguage == "auto" && store.downloadedLanguageCodes.count > 1,
            "downloadedMap": downloadedMap,
            "context": String(context.suffix(400)),
            // The recognizer pairs up neighbouring words. The bar keeps entries apart.
            "vocabulary": PersonalDictionary.shared.entries.map(\.word).joined(separator: " | "),
            "session": session,
        ]
        if let microphone = store.microphone {
            payload["microphone"] = ["name": microphone.name, "builtIn": microphone.isBuiltIn]
        }
        #if DEBUG
        debugWavFed = false
        if Self.debugDictationWavURL() != nil {
            payload["skipMic"] = true
        }
        #endif

        guard let jsonData = try? JSONSerialization.data(withJSONObject: payload),
              let jsonStr = String(data: jsonData, encoding: .utf8) else { return }

        // Becomes .listening when the microphone is really open, not before.
        state = .loadingModel(resolved.pack.name)
        startLevelDecay()
        engineLog.info("Starting dictation pack=\(resolved.pack.id, privacy: .public) lang=\(resolved.lang, privacy: .public)")
        // tinyasrStart is async. Returning a Promise makes WKWebView raise
        // "JavaScript execution returned a result of an unsupported type".
        let microphone = store.microphone
        startTask = Task { @MainActor in
            await Self.activateCaptureSession(microphone: microphone)
            evaluateJS("void window.tinyasrStart(\(jsonStr))", label: "tinyasrStart", reportFailure: true)
        }
    }

    /// Loads the model for the current language ahead of time, so the first
    /// dictation does not wait for it.
    func prepareModel() {
        guard isEngineReady, state == .ready,
              let pack = store.resolvedPackAndLanguage()?.pack, pack.id != loadedPackID,
              let file = Self.jsString(pack.file), let id = Self.jsString(pack.id) else { return }
        evaluateJS("void window.tinyasrPreload(\(file), \(id))", label: "tinyasrPreload")
    }

    private static func jsString(_ text: String) -> String? {
        (try? JSONEncoder().encode(text)).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Stops for a keyboard that is going away. The engine outlives it, so what
    /// was said is cleared here and the rest goes only to whoever started it.
    func abandonDictation() {
        isAbandoned = true
        stopDictation()
        livePartial = ""
        sessionText = ""
    }

    func stopDictation() {
        pendingStartAfterLoad = false
        guard state == .listening || isLoadingModel else { return }
        state = .finalizing
        stopGeneration += 1
        let generation = stopGeneration
        let started = startTask
        Task { @MainActor in
            await started?.value
            evaluateJS("void window.tinyasrStop()", label: "tinyasrStop")
        }
        Task { @MainActor in
            // Give up only when the engine goes silent. After a long dictation it can
            // still be catching up, and stopping it then would drop the last words.
            self.lastEngineMessageAt = Date()
            while Date().timeIntervalSince(self.lastEngineMessageAt) < 8 {
                try? await Task.sleep(for: .milliseconds(500))
                guard self.stopGeneration == generation, self.state == .finalizing else { return }
            }
            self.publishLevel(0)
            self.livePartial = ""
            self.state = .ready
            self.deactivateCaptureSession()
            let fallback = self.sessionText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !fallback.isEmpty {
                self.onFinalizedText?(fallback)
            }
        }
    }

    private func evaluateJS(_ script: String, label: String, reportFailure: Bool = false) {
        webView?.evaluateJavaScript(script) { [weak self] _, error in
            guard let self else { return }
            if let error {
                let message = Self.describeJSError(error)
                engineLog.error("JS \(label, privacy: .public) failed: \(message, privacy: .public)")
                if reportFailure {
                    Task { @MainActor in
                        self.state = .error(message)
                    }
                }
            }
        }
    }

    private static func describeJSError(_ error: Error) -> String {
        let ns = error as NSError
        if let message = ns.userInfo["WKJavaScriptExceptionMessage"] as? String, !message.isEmpty {
            let line = ns.userInfo["WKJavaScriptExceptionLineNumber"] ?? "?"
            let column = ns.userInfo["WKJavaScriptExceptionColumnNumber"] ?? "?"
            return "\(message) (line \(line):\(column))"
        }
        return error.localizedDescription
    }

    private var isLoadingModel: Bool {
        if case .loadingModel = state { return true }
        return false
    }

    private func processDictation(_ text: String) -> String {
        // Lists are only formed from the finished transcript. Live text arrives in
        // fragments, so markers would appear and vanish while the user speaks.
        let processed = DictationPostProcessor.apply(text, cleanup: store.cleanupTranscripts, personalize: personalize)
        return store.dictationStyle.apply(processed, isFinished: false)
    }

    private func personalize(_ text: String) -> String {
        let language = (detectedLanguage ?? store.resolvedPackAndLanguage()?.lang)?.split(separator: "-").first.map(String.init)
        let own = PersonalVocabulary.apply(text, entries: PersonalDictionary.shared.entries) {
            PersonalVocabulary.systemKnows($0, language: language)
        }
        return textReplacements.apply(to: own)
    }

    private func liveDisplayText() -> String {
        [sessionText, livePartial]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: sessionText.hasSuffix("\n") || livePartial.hasPrefix("\n") ? "" : " ")
    }

    /// The finish pass sometimes returns only the last phrase. Keep the longer
    /// live transcript when the final string is just a trailing fragment.
    static func preservedTranscript(final: String, live: String) -> String {
        let finished = final.trimmingCharacters(in: .whitespacesAndNewlines)
        let heard = live.trimmingCharacters(in: .whitespacesAndNewlines)
        if finished.isEmpty { return heard }
        if heard.isEmpty { return finished }
        if heard.count > finished.count + 8,
           heard.localizedCaseInsensitiveContains(finished) || finished.count * 2 < heard.count {
            return heard
        }
        return finished
    }

    /// Opening the session can take a few hundred milliseconds. On the main thread
    /// that would freeze the keys.
    nonisolated static let audioQueue = DispatchQueue(label: "com.jasonpraful.oakenkey.audio", qos: .userInitiated)

    private static func activateCaptureSession(microphone: Microphone?) async {
        await withCheckedContinuation { done in
            audioQueue.async {
                openCaptureSession(microphone: microphone)
                done.resume()
            }
        }
    }

    private nonisolated static func openCaptureSession(microphone: Microphone?) {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [.defaultToSpeaker, .mixWithOthers, .allowBluetoothHFP]
            )
            // iOS mutes haptics while recording unless asked not to. The oak key
            // still has to knock when it is locked or released.
            try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
            // Nil goes back to the one iOS would use, also when the chosen one is away.
            let input = microphone.flatMap { chosen in session.availableInputs?.first { $0.uid == chosen.id } }
            try? session.setPreferredInput(input)
            try session.setActive(true)
            engineLog.info("Capture session active rate=\(session.sampleRate, privacy: .public)")
        } catch {
            engineLog.error("Capture session failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func feedDebugWavIfNeeded() {
        #if DEBUG
        guard !debugWavFed, let url = Self.debugDictationWavURL() else { return }
        debugWavFed = true
        guard let samples = Self.pcm16kMono(from: url), !samples.isEmpty else {
            engineLog.error("Debug wav could not be read")
            return
        }
        engineLog.info("Feeding debug wav samples=\(samples.count, privacy: .public)")
        Task { @MainActor in
            let chunk = 1600
            var offset = 0
            while offset < samples.count, self.state == .listening {
                let end = min(offset + chunk, samples.count)
                let slice = Array(samples[offset..<end])
                let data = slice.withUnsafeBufferPointer { Data(buffer: $0) }
                let b64 = data.base64EncodedString()
                engineLog.info("feed chunk \(offset / chunk, privacy: .public)")
                self.evaluateJS("window.tinyasrPushPcm(\"\(b64)\")", label: "tinyasrPushPcm")
                self.publishLevel(Self.speechLevel(rms: Self.rms(slice)))
                offset = end
                try? await Task.sleep(for: .milliseconds(80))
            }
            if self.state == .listening {
                self.publishLevel(0)
            }
        }
        #endif
    }

    /// Maps microphone RMS onto 0...1. A loud syllable sits near the top, and
    /// the square root keeps the quieter gaps between words visible.
    static func speechLevel(rms: Float) -> Float {
        let scaled = min(1, max(0, rms / 0.22))
        return sqrt(scaled)
    }

    private static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for sample in samples {
            sum += sample * sample
        }
        return sqrt(sum / Float(samples.count))
    }

    private func publishLevel(_ level: Float) {
        audioLevel = level
        lastLevelAt = Date()
        #if DEBUG
        engineLog.info("meter \(level, privacy: .public)")
        #endif
    }

    /// If capture or the speech thread stops delivering levels, ease the meter
    /// down so the bars do not freeze at the last loud sample.
    private func startLevelDecay() {
        levelDecayTask?.cancel()
        levelDecayTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
                switch self.state {
                case .listening:
                    if Date().timeIntervalSince(self.lastLevelAt) > 0.18, self.audioLevel > 0.02 {
                        self.audioLevel *= 0.72
                        #if DEBUG
                        engineLog.info("decay \(self.audioLevel, privacy: .public)")
                        #endif
                    }
                case .booting, .loadingModel:
                    continue
                case .ready, .finalizing, .error:
                    return
                }
            }
        }
    }

    #if DEBUG
    private static func debugDictationWavURL() -> URL? {
        guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ModelStore.appGroupID) else {
            return nil
        }
        let url = group.appendingPathComponent("qa-dictate.wav")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private static func pcm16kMono(from url: URL) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let frameCount = AVAudioFrameCount(file.length)
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else { return nil }
        do {
            try file.read(into: buffer)
        } catch {
            return nil
        }
        guard let channel = buffer.floatChannelData?[0] else { return nil }
        let input = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        if abs(format.sampleRate - 16000) < 1 {
            return input
        }
        let ratio = format.sampleRate / 16000
        let outCount = max(1, Int(Double(input.count) / ratio))
        var output = [Float](repeating: 0, count: outCount)
        for i in 0..<outCount {
            let src = Double(i) * ratio
            let left = min(input.count - 1, Int(src))
            let right = min(input.count - 1, left + 1)
            let frac = Float(src - Double(left))
            output[i] = input[left] + (input[right] - input[left]) * frac
        }
        return output
    }
    #endif

    private func deactivateCaptureSession() {
        Self.audioQueue.async {
            do {
                try AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
            } catch {
                engineLog.error("Capture session deactivate failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

extension TinyASRWebEngine: WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isPageLoaded = true
        engineLog.info("WKWebView finished loading engine HTML")
        evaluateJS("void window.tinyasrBoot()", label: "tinyasrBoot", reportFailure: true)
        if pendingStartAfterLoad {
            pendingStartAfterLoad = false
            startDictation(context: pendingContext)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        engineLog.error("WKWebView navigation failed: \(error.localizedDescription, privacy: .public)")
        state = .error(error.localizedDescription)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        engineLog.error("WKWebView provisional navigation failed: \(error.localizedDescription, privacy: .public)")
        state = .error(error.localizedDescription)
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        decisionHandler(type == .microphone ? .grant : .deny)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        engineLog.error("WKWebView content process terminated; reloading engine")
        isPageLoaded = false
        isEngineReady = false
        loadedPackID = nil
        state = .booting
        webView.loadHTMLString(Self.engineHTML, baseURL: URL(string: "https://keyboard.oakenkey.local/"))
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }
        lastEngineMessageAt = Date()
        if let from = body["session"] as? Int, from != session { return }
        if isAbandoned, ["partial", "commit", "replace"].contains(type) { return }

        switch type {
        case "log":
            let level = body["level"] as? String ?? "info"
            let message = body["message"] as? String ?? ""
            if level == "error" {
                engineLog.error("JS: \(message, privacy: .public)")
            } else {
                engineLog.info("JS: \(message, privacy: .public)")
            }
        case "loadAsset":
            if let reqID = body["id"] as? Int,
               let bucket = body["bucket"] as? String,
               let filename = body["filename"] as? String {
                deliverAsset(reqID: reqID, bucket: bucket, filename: filename)
            }
        case "ready":
            engineLog.info("TinyASR WASM engine ready")
            isEngineReady = true
            // A dictation may already be waiting for the engine.
            if state == .booting { state = .ready }
            prepareModel()
        case "modelLoaded":
            loadedPackID = body["packID"] as? String
            engineLog.info("Model ready")
        case "capturing":
            guard isLoadingModel else { break }
            engineLog.info("Microphone open")
            state = .listening
            feedDebugWavIfNeeded()
        case "level":
            if let lvl = body["value"] as? Double {
                publishLevel(Float(lvl))
            }
        case "language":
            if let lang = body["lang"] as? String, !lang.isEmpty {
                detectedLanguage = lang
                store.rememberDetectedLanguage(lang)
            }
        case "eou":
            break
        case "partial":
            livePartial = processDictation(body["text"] as? String ?? "")
            onLiveText?(liveDisplayText())
        case "commit":
            let text = processDictation(body["text"] as? String ?? "")
            if !text.isEmpty {
                livePartial = ""
                if sessionText.isEmpty {
                    sessionText = text
                } else if text.hasPrefix("\n") || sessionText.hasSuffix("\n") {
                    sessionText += text
                } else {
                    sessionText += " " + text
                }
                onCommittedText?(sessionText)
                onLiveText?(sessionText)
            }
        case "replace":
            let text = processDictation(body["text"] as? String ?? "")
            if !text.isEmpty {
                livePartial = ""
                sessionText = text
                onReplacedText?(text)
                onLiveText?(text)
            }
        case "stopped":
            if let lang = body["lang"] as? String, !lang.isEmpty {
                detectedLanguage = lang
                store.rememberDetectedLanguage(lang)
            }
            let raw = (body["text"] as? String ?? sessionText)
            let processed = DictationPostProcessor.apply(
                raw.isEmpty ? sessionText : raw,
                words: SpokenPunctuation.words(from: body["words"]),
                eouProbability: SpokenPunctuation.eouProbability(from: body["eou"]),
                cleanup: store.cleanupTranscripts,
                formatLists: store.formatLists,
                // The text so far already has these. Doing it twice could expand them again.
                personalize: raw.isEmpty ? { $0 } : personalize
            )
            let live = liveDisplayText()
            let finalText = store.dictationStyle.apply(
                Self.preservedTranscript(final: processed, live: live.isEmpty ? sessionText : live)
            )
            stopGeneration += 1
            publishLevel(0)
            livePartial = ""
            if !finalText.isEmpty, !isAbandoned {
                sessionText = finalText
            }
            state = .ready
            deactivateCaptureSession()
            if !finalText.isEmpty {
                onFinalizedText?(finalText)
            }
        case "error":
            let msg = body["message"] as? String ?? "Speech engine error"
            engineLog.error("Engine error: \(msg, privacy: .public)")
            stopGeneration += 1
            publishLevel(0)
            state = .error(msg)
            deactivateCaptureSession()
        default:
            break
        }
    }

    private func deliverAsset(reqID: Int, bucket: String, filename: String) {
        let targetURL: URL?
        if bucket == "core" {
            let name = (filename as NSString).deletingPathExtension
            let ext = (filename as NSString).pathExtension
            targetURL = Bundle.main.url(forResource: name, withExtension: ext)
        } else if bucket == "models" {
            targetURL = store.modelsDirectory.appendingPathComponent(filename)
        } else {
            targetURL = nil
        }

        guard let fileURL = targetURL,
              let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else {
            engineLog.error("Missing asset \(bucket, privacy: .public)/\(filename, privacy: .public)")
            let safeName = filename.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "\"", with: "")
            evaluateJS("window.__tinyasrAssetFail(\(reqID), \"Missing asset: \(safeName)\")", label: "assetFail")
            return
        }

        engineLog.info("Delivering asset \(filename, privacy: .public) (\(data.count) bytes)")
        Task { @MainActor in
            await self.deliverAssetChunks(reqID: reqID, data: data)
        }
    }

    private func deliverAssetChunks(reqID: Int, data: Data) async {
        let total = data.count
        let chunkSize = 512 * 1024
        do {
            try await evaluateJSAsync("window.__tinyasrAssetBegin(\(reqID), \(total))", label: "assetBegin")
            var offset = 0
            while offset < total {
                let end = min(offset + chunkSize, total)
                let range = offset..<end
                // Packs are tens of megabytes. Encoding here would stall typing.
                let b64 = await Task.detached { data[range].base64EncodedString() }.value
                try await evaluateJSAsync(
                    "window.__tinyasrAssetChunk(\(reqID), \(offset), \"\(b64)\")",
                    label: "assetChunk"
                )
                offset = end
            }
            try await evaluateJSAsync("window.__tinyasrAssetDone(\(reqID))", label: "assetDone")
        } catch {
            let message = Self.describeJSError(error)
            engineLog.error("Asset delivery failed: \(message, privacy: .public)")
            evaluateJS("window.__tinyasrAssetFail(\(reqID), \"Asset delivery failed\")", label: "assetFail")
        }
    }

    private func evaluateJSAsync(_ script: String, label: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            guard let webView else {
                continuation.resume(throwing: NSError(domain: "TinyASR", code: 1, userInfo: [NSLocalizedDescriptionKey: "Engine web view is not mounted"]))
                return
            }
            webView.evaluateJavaScript(script) { _, error in
                if let error {
                    engineLog.error("JS \(label, privacy: .public) failed: \(Self.describeJSError(error), privacy: .public)")
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }
}

private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

extension TinyASRWebEngine {
    /// Embedded TinyASR runner. Audio is 16 kHz mono float in [-1, 1], matching the library.
    private static let engineHTML: String = """
    <!doctype html>
    <html>
    <head><meta charset="utf-8"></head>
    <body>
    <script>
    const post = (obj) => window.webkit.messageHandlers.tinyasr.postMessage(obj);
    const postFrom = (cfg, message) => post({ ...message, session: cfg ? cfg.session : undefined });
    const log = (level, message) => post({ type: "log", level, message: String(message) });
    window.addEventListener("error", (event) => {
      const message = event.error ? String(event.error) : String(event.message || "JavaScript error");
      log("error", message + " @ " + (event.lineno || "?") + ":" + (event.colno || "?"));
      post({ type: "error", message: "JS: " + message });
    });
    window.addEventListener("unhandledrejection", (event) => {
      const message = String(event.reason || "Unhandled promise rejection");
      log("error", "unhandledrejection " + message);
      post({ type: "error", message: "JS: " + message });
    });
    let ex = null, MEM = null;
    let vadBytes = null, paraBytes = null;
    let loadedFile = null, loadedModelPtr = 0;
    let lidHandle = 0, lidLangs = [];
    let sessionPtr = 0;
    let mediaStream = null, audioCtx = null, procNode = null, workletNode = null;
    let running = false;
    let collectedChunks = [];
    let heardChunks = [];
    let recordedChunks = [];
    let pcmQueue = [];
    let paraWords = [];
    let autoDetectPending = false;
    let detecting = false;
    let heardSamples = 0;
    let lidStep = 0;
    let lidNextAt = 0;
    let lidAgreed = 0;
    let lidConfirmed = false;
    let lastEou = null;
    const LID_AT = [[1, 0.85], [2, 0.75], [5, 0.6], [10, 0.6], [20, 0.6]];
    const LID_MOVE = 0.4;
    const LID_SURE = 0.9;
    let activeConfig = null;
    let resampleState = { t: 0, prev: 0, prevFiltered: 0 };
    let firstPcmLogged = false;
    let draining = false;
    let drainWaiters = [];
    let lastLevelPost = 0;
    let emitLive = true;

    const mem = () => new Uint8Array(ex.memory.buffer);
    function readStr(p) {
      if (!p) return "";
      const m = mem();
      let e = p;
      while (m[e]) e++;
      return new TextDecoder().decode(m.slice(p, e));
    }
    function allocBytes(u8) {
      const p = ex.tinyasr_alloc(u8.length);
      mem().set(u8, p);
      return [p, u8.length];
    }
    function allocCStr(s) {
      return allocBytes(new TextEncoder().encode(s + "\\0"));
    }
    function freeBuf([p, n]) { ex.tinyasr_dealloc(p, n); }
    function withF32(f32, fn) {
      const p = ex.tinyasr_alloc(f32.length * 4);
      new Float32Array(ex.memory.buffer, p, f32.length).set(f32);
      try { return fn(p); } finally { ex.tinyasr_dealloc(p, f32.length * 4); }
    }

    let nextAssetID = 1;
    const assetReqs = new Map();

    window.__tinyasrAssetBegin = (id, total) => {
      const r = assetReqs.get(id);
      if (r) r.buf = new Uint8Array(total);
    };
    window.__tinyasrAssetChunk = (id, offset, b64) => {
      const r = assetReqs.get(id);
      if (!r || !r.buf) return;
      const bin = atob(b64);
      const buf = r.buf;
      for (let i = 0; i < bin.length; i++) buf[offset + i] = bin.charCodeAt(i);
    };
    window.__tinyasrAssetDone = (id) => {
      const r = assetReqs.get(id);
      if (!r) return;
      assetReqs.delete(id);
      r.resolve(r.buf);
    };
    window.__tinyasrAssetFail = (id, msg) => {
      const r = assetReqs.get(id);
      if (!r) return;
      assetReqs.delete(id);
      r.reject(new Error(msg));
    };

    function fetchBytes(bucket, filename) {
      return new Promise((resolve, reject) => {
        const id = nextAssetID++;
        assetReqs.set(id, { resolve, reject, buf: null });
        post({ type: "loadAsset", id, bucket, filename });
      });
    }

    // Same engine and results. Relaxed SIMD runs the int4 layers much faster,
    // but older WebKit versions cannot compile it.
    async function fetchWasm() {
      const relaxed = await fetchBytes("core", "tinyasr-relaxed.wasm").catch(() => null);
      if (relaxed && WebAssembly.validate(relaxed)) return relaxed;
      log("info", "relaxed SIMD unavailable, using the baseline engine");
      return fetchBytes("core", "tinyasr.wasm");
    }

    let markBooted;
    const booted = new Promise((resolve) => { markBooted = resolve; });

    window.tinyasrBoot = async () => {
      log("info", "tinyasrBoot start");
      try {
        const [wasmBuf, vad, para, lid] = await Promise.all([
          fetchWasm(),
          fetchBytes("core", "silero_vad.onnx"),
          fetchBytes("core", "tinypar.tpar"),
          fetchBytes("core", "tinylid.bin").catch(() => null),
        ]);
        vadBytes = vad;
        paraBytes = para;
        const now = () => performance.now() / 1000;
        const inst = await WebAssembly.instantiate(wasmBuf, { env: { now } });
        ex = inst.instance.exports;
        MEM = ex.memory;

        if (lid && ex.tinylid_load) {
          const p = ex.tinylid_alloc(lid.length);
          mem().set(lid, p);
          lidHandle = ex.tinylid_load(p, lid.length);
          ex.tinylid_dealloc(p, lid.length);
          if (lidHandle) {
            if (ex.tinylid_set_vad) {
              const vp = ex.tinylid_alloc(vadBytes.length);
              mem().set(vadBytes, vp);
              ex.tinylid_set_vad(lidHandle, vp, vadBytes.length);
              ex.tinylid_dealloc(vp, vadBytes.length);
            }
            const count = ex.tinylid_num_languages(lidHandle);
            lidLangs = [];
            for (let i = 0; i < count; i++) lidLangs.push(readStr(ex.tinylid_language(lidHandle, i)));
          }
        }
        log("info", "tinyasrBoot ready");
        markBooted(true);
        post({ type: "ready" });
      } catch (err) {
        log("error", "tinyasrBoot failed: " + String(err));
        markBooted(false);
        post({ type: "error", message: String(err) });
      }
    };

    // One load at a time, so a start during a preload waits for it instead of
    // loading the same model twice.
    let modelLoads = Promise.resolve();
    function ensureModelLoaded(file, packID) {
      const load = modelLoads.then(() => loadModel(file, packID));
      modelLoads = load.catch(() => {});
      return load;
    }

    window.tinyasrPreload = async (file, packID) => {
      if (running) return;
      try { await ensureModelLoaded(file, packID); }
      catch (err) { log("error", "preload failed: " + String(err)); }
    };

    async function loadModel(file, packID) {
      if (loadedFile === file && loadedModelPtr) return;
      if (loadedModelPtr) {
        ex.tinyasr_free(loadedModelPtr);
        loadedModelPtr = 0;
        loadedFile = null;
      }
      const modelBytes = await fetchBytes("models", file);
      const a = allocBytes(modelBytes);
      const v = allocBytes(vadBytes);
      const err = ex.tinyasr_alloc(256);
      const m = ex.tinyasr_load(a[0], a[1], v[0], v[1], err, 256);
      freeBuf(a); freeBuf(v);
      const errMsg = readStr(err);
      ex.tinyasr_dealloc(err, 256);
      if (!m) throw new Error(errMsg || "Could not load " + file);
      if (paraBytes && ex.tinyasr_set_para) {
        const pb = allocBytes(paraBytes);
        const pe = ex.tinyasr_alloc(256);
        ex.tinyasr_set_para(m, pb[0], pb[1], pe, 256);
        freeBuf(pb); ex.tinyasr_dealloc(pe, 256);
      }
      loadedModelPtr = m;
      loadedFile = file;
      post({ type: "modelLoaded", packID });
    }

    function applyContext() {
      if (!sessionPtr || !ex.tinyasr_session_set_context || !activeConfig) return;
      const ctx = (activeConfig.context || "").trim();
      const words = (activeConfig.vocabulary || "").trim();
      if (!ctx && !words) return;
      // The first slot counts most, so the user's own words go before nearby text.
      const first = allocCStr(words || ctx);
      const second = words && ctx ? allocCStr(ctx) : null;
      ex.tinyasr_session_set_context(sessionPtr, first[0], second ? second[0] : 0, 0, 0);
      freeBuf(first);
      if (second) freeBuf(second);
    }

    function openSession(lang) {
      if (sessionPtr) { ex.tinyasr_session_free(sessionPtr); sessionPtr = 0; }
      const l = allocCStr(lang);
      const err = ex.tinyasr_alloc(512);
      mem()[err] = 0;
      // beam 0 = library default 4 for the full-context finish pass. Keep low_cpu
      // at 0: it checks for sentence ends less often and can drop a whole sentence.
      const s = ex.tinyasr_session_new(loadedModelPtr, l[0], ex.tinyasr_clock(), 0, 0, err, 512);
      const errMsg = readStr(err);
      freeBuf(l); ex.tinyasr_dealloc(err, 512);
      if (!s) throw new Error(errMsg || "Could not create TinyASR session for " + lang);
      sessionPtr = s;
      applyContext();
    }

    function joinWords(ws) {
      return (ws || []).map((w, i) => {
        if (w.text === "\\n" || w.text === "\\n\\n") return w.text;
        return (i && !w.join ? " " : "") + (w.text || "");
      }).join("").trim();
    }

    function handleEvents(events) {
      if (!Array.isArray(events)) return;
      for (const ev of events) {
        if (ev.type === "partial") {
          const text = joinWords([...(ev.open || []), ...(ev.tail || [])]);
          if (emitLive) postFrom(activeConfig, { type: "partial", text });
        } else if (ev.type === "commit") {
          const words = ev.words || [];
          const chunkText = joinWords(words);
          paraWords.push(...words);
          if (emitLive && chunkText) postFrom(activeConfig, { type: "commit", text: chunkText });
        } else if (ev.type === "replace") {
          paraWords = [...(ev.words || [])];
          const fullText = joinWords(paraWords);
          if (emitLive && fullText) postFrom(activeConfig, { type: "replace", text: fullText });
        } else if (ev.type === "eou") {
          lastEou = { at: ev.at, p: ev.p };
          post({ type: "eou", at: ev.at, p: ev.p });
        }
      }
    }

    function mergeChunks(chunks) {
      const total = chunks.reduce((s, c) => s + c.length, 0);
      const merged = new Float32Array(total);
      let off = 0;
      for (const c of chunks) { merged.set(c, off); off += c.length; }
      return merged;
    }

    function speechOnly(pcm) {
      if (!pcm || !pcm.length) return new Float32Array(0);
      if (!lidHandle || !ex.tinylid_speech) return pcm;
      const a = ex.tinylid_alloc(pcm.length * 4);
      new Float32Array(ex.memory.buffer, a, pcm.length).set(pcm);
      const out = ex.tinylid_alloc(pcm.length * 4);
      const n = Number(ex.tinylid_speech(lidHandle, a, pcm.length, out));
      let speech = new Float32Array(0);
      if (n > 0) speech = new Float32Array(ex.memory.buffer, out, n).slice();
      ex.tinylid_dealloc(a, pcm.length * 4);
      ex.tinylid_dealloc(out, pcm.length * 4);
      return speech;
    }

    function detectLanguage(pcm) {
      if (!lidHandle || !pcm || !pcm.length) return null;
      const candidates = Object.keys((activeConfig && activeConfig.downloadedMap) || {}).join(",");
      const a = ex.tinylid_alloc(pcm.length * 4);
      new Float32Array(ex.memory.buffer, a, pcm.length).set(pcm);
      if (ex.tinylid_detect && candidates) {
        const langPtr = ex.tinylid_alloc(32);
        const pPtr = ex.tinylid_alloc(4);
        const candBytes = new TextEncoder().encode(candidates + "\\0");
        const candPtr = ex.tinylid_alloc(candBytes.length);
        mem().set(candBytes, candPtr);
        const rc = ex.tinylid_detect(lidHandle, a, pcm.length, candPtr, langPtr, 32, pPtr);
        const lang = readStr(langPtr);
        const p = new Float32Array(ex.memory.buffer, pPtr, 1)[0];
        ex.tinylid_dealloc(candPtr, candBytes.length);
        ex.tinylid_dealloc(a, pcm.length * 4);
        ex.tinylid_dealloc(langPtr, 32);
        ex.tinylid_dealloc(pPtr, 4);
        if (rc === 1 && lang && lang !== "nospeech" && lang !== "other") return { lang, p };
        return null;
      }
      const o = ex.tinylid_alloc(lidLangs.length * 4);
      const rc = ex.tinylid_predict(lidHandle, a, pcm.length, 16000, 0, o);
      const probs = new Float32Array(ex.memory.buffer, o, lidLangs.length).slice();
      ex.tinylid_dealloc(a, pcm.length * 4);
      ex.tinylid_dealloc(o, lidLangs.length * 4);
      if (rc !== 0) return null;
      let bestLang = null, bestProb = 0.25;
      const dlMap = (activeConfig && activeConfig.downloadedMap) || {};
      for (let i = 0; i < lidLangs.length; i++) {
        const code = lidLangs[i];
        if (dlMap[code] && probs[i] > bestProb) {
          bestProb = probs[i];
          bestLang = code;
        }
      }
      return bestLang ? { lang: bestLang, p: bestProb } : null;
    }

    function pushSession(pcm) {
      if (!sessionPtr || !pcm || !pcm.length) return;
      const json = readStr(withF32(pcm, p => ex.tinyasr_session_push(sessionPtr, p, pcm.length)));
      if (json) handleEvents(JSON.parse(json));
    }

    async function switchLanguage(lang, verdict) {
      const dlMap = (activeConfig && activeConfig.downloadedMap) || {};
      const file = dlMap[lang] || activeConfig.file;
      log("info", "tinylid switched " + activeConfig.lang + " -> " + lang + " p=" + (verdict ? verdict.p.toFixed(2) : "0"));
      activeConfig.lang = lang;
      activeConfig.file = file;
      await ensureModelLoaded(file, file.replace(".tzf", ""));
      paraWords = [];
      lastEou = null;
      openSession(lang);
      const replay = mergeChunks(recordedChunks);
      collectedChunks = [];
      pcmQueue = [];
      if (replay.length) pushSession(replay);
      postFrom(activeConfig, { type: "language", lang });
    }

    async function maybeCheckLanguage(finalCheck) {
      if (!autoDetectPending || detecting || !activeConfig) return;
      if (finalCheck ? lidConfirmed : lidStep >= LID_AT.length || heardSamples < lidNextAt) return;
      const raw = mergeChunks(recordedChunks);
      const speech = speechOnly(raw);
      const heard = speech.length ? speech : raw;
      const sec = heard.length / 16000;
      let minP = 0.6;
      if (!finalCheck) {
        const need = LID_AT[lidStep][0];
        minP = LID_AT[lidStep][1];
        if (sec < need) {
          // The step needs at least this much more audio. Scanning the whole
          // recording before then only slows long dictation down.
          lidNextAt = heardSamples + Math.max(0.25, need - sec) * 16000;
          return;
        }
      } else if (sec < 0.5) {
        return;
      }
      detecting = true;
      try {
        if (!finalCheck) lidStep += 1;
        const window = heard.slice(0, Math.min(heard.length, 30 * 16000));
        const verdict = detectLanguage(window);
        const dlMap = activeConfig.downloadedMap || {};
        if (!verdict) return;
        const usable = !!dlMap[verdict.lang];
        if (!finalCheck) {
          if (verdict.p < minP || !usable) {
            log("info", "tinylid unsure " + verdict.lang + " p=" + verdict.p.toFixed(2) + " at " + sec.toFixed(1) + "s");
            return;
          }
          if (lidConfirmed && verdict.lang !== activeConfig.lang && verdict.p < 0.8) return;
          lidConfirmed = true;
          if (verdict.lang === activeConfig.lang) {
            // Two confident checks in a row settle it. Later ones cost the most.
            lidAgreed = verdict.p >= LID_SURE ? lidAgreed + 1 : 0;
            if (lidAgreed >= 2) lidStep = LID_AT.length;
            postFrom(activeConfig, { type: "language", lang: verdict.lang });
            log("info", "tinylid kept " + verdict.lang + " p=" + verdict.p.toFixed(2));
            return;
          }
          lidAgreed = 0;
          await switchLanguage(verdict.lang, verdict);
          return;
        }
        const moveThreshold = LID_MOVE;
        if (usable && verdict.lang !== activeConfig.lang && verdict.p >= moveThreshold) {
          await switchLanguage(verdict.lang, verdict);
        } else if (usable) {
          postFrom(activeConfig, { type: "language", lang: verdict.lang === activeConfig.lang ? verdict.lang : activeConfig.lang });
        }
      } catch (err) {
        log("error", "language check failed: " + String(err));
      } finally {
        detecting = false;
        if (pcmQueue.length) scheduleDrain();
        else finishDrainWaiters();
      }
    }

    function pcmFromB64(b64) {
      const bin = atob(b64);
      const bytes = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      return new Float32Array(bytes.buffer, bytes.byteOffset, Math.floor(bytes.byteLength / 4));
    }

    function enqueuePcm16k(pcm16k) {
      if (!running || !pcm16k || !pcm16k.length) return;
      let peak = 0;
      for (let i = 0; i < pcm16k.length; i++) {
        const v = Math.abs(pcm16k[i]);
        if (v > peak) peak = v;
      }
      if (!firstPcmLogged) {
        firstPcmLogged = true;
        log("info", "first pcm chunk samples=" + pcm16k.length + " peak=" + peak.toFixed(4));
      }
      const now = performance.now();
      if (now - lastLevelPost >= 50) {
        lastLevelPost = now;
        let sum = 0;
        for (let i = 0; i < pcm16k.length; i++) {
          const v = pcm16k[i];
          sum += v * v;
        }
        const rms = Math.sqrt(sum / pcm16k.length);
        const scaled = Math.min(1, Math.max(0, rms / 0.22));
        postFrom(activeConfig, { type: "level", value: Math.sqrt(scaled) });
      }
      const copy = new Float32Array(pcm16k);
      recordedChunks.push(copy);
      pcmQueue.push(copy);
      scheduleDrain();
    }

    // WebKit throttles timers in small or hidden web views and in Low Power Mode.
    // One timer per audio chunk can then take longer than the audio itself, so a
    // long dictation never catches up. Messages are not throttled, and they still
    // let microphone events in between chunks.
    const drainChannel = new MessageChannel();
    drainChannel.port1.onmessage = () => drainQueue();

    function scheduleDrain() {
      if (draining) return;
      draining = true;
      drainChannel.port2.postMessage(0);
    }

    function finishDrainWaiters() {
      if (pcmQueue.length || draining || detecting) return;
      const waiters = drainWaiters;
      drainWaiters = [];
      waiters.forEach((fn) => fn());
    }

    function drainQueue() {
      try {
        if (pcmQueue.length && !detecting) {
          // One chunk per turn so microphone level messages can reach the meter
          // while the recognizer is busy.
          const copy = pcmQueue.shift();
          heardSamples += copy.length;
          if (!emitLive) post({ type: "catchingUp" });
          if (detecting || !sessionPtr) {
            collectedChunks.push(copy);
          } else {
            try {
              pushSession(copy);
            } catch (err) {
              log("error", "session push failed: " + String(err));
              post({ type: "error", message: String(err) });
            }
          }
          if (autoDetectPending && sessionPtr) {
            maybeCheckLanguage(false).catch((err) => log("error", String(err)));
          }
        }
      } finally {
        draining = false;
        if (pcmQueue.length && !detecting) scheduleDrain();
        else finishDrainWaiters();
      }
    }

    function waitForDrain() {
      if (!pcmQueue.length && !draining && !detecting) return Promise.resolve();
      return new Promise((resolve) => drainWaiters.push(resolve));
    }

    function flushCollected() {
      if (!sessionPtr || !collectedChunks.length) return;
      const leftover = mergeChunks(collectedChunks);
      collectedChunks = [];
      if (leftover.length) pushSession(leftover);
    }

    function finishLiveSession() {
      flushCollected();
      if (!sessionPtr) return;
      const json = readStr(ex.tinyasr_session_finish(sessionPtr));
      ex.tinyasr_session_free(sessionPtr);
      sessionPtr = 0;
      if (json) handleEvents(JSON.parse(json));
    }

    async function decodeRecording() {
      if (!activeConfig) return;
      if (autoDetectPending && recordedChunks.length) {
        await maybeCheckLanguage(true);
      }
      const full = mergeChunks(recordedChunks);
      if (!full.length) return;
      paraWords = [];
      openSession(activeConfig.lang);
      pushSession(full);
      finishLiveSession();
    }

    window.tinyasrPushPcm = (b64) => {
      if (!running) return;
      enqueuePcm16k(pcmFromB64(b64));
    };

    window.tinyasrPushNativePcm = (rate, b64) => {
      if (!running) return;
      enqueuePcm16k(downsampleChunk(pcmFromB64(b64), rate || 16000));
    };

    function downsampleChunk(input, inRate) {
      if (inRate === 16000) return new Float32Array(input);
      const ratio = inRate / 16000;
      const filtered = new Float32Array(input.length);
      for (let j = 0; j < input.length; j++) {
        const a = j > 0 ? input[j - 1] : resampleState.prev;
        const b = input[j];
        const d = j + 1 < input.length ? input[j + 1] : input[j];
        filtered[j] = ratio >= 2 ? (a + b + d) / 3 : b;
      }
      const out = [];
      let t = resampleState.t;
      while (t < input.length - 1) {
        const k = Math.floor(t);
        const f = t - k;
        const a = k < 0 ? resampleState.prevFiltered : filtered[k];
        const b = filtered[k + 1];
        out.push(a + (b - a) * f);
        t += ratio;
      }
      resampleState.t = t - input.length;
      resampleState.prev = input[input.length - 1];
      resampleState.prevFiltered = filtered[filtered.length - 1];
      return Float32Array.from(out);
    }

    async function requestMic(raw, deviceId) {
      const audio = { channelCount: 1, echoCancellation: !raw, noiseSuppression: !raw, autoGainControl: !raw };
      // Not "exact", so a headset that just went away does not stop the dictation.
      if (deviceId) audio.deviceId = { ideal: deviceId };
      return navigator.mediaDevices.getUserMedia({ audio });
    }

    // The engine picks its own input, so the choice has to be made here too. Names
    // stay hidden until the microphone has been open once.
    async function chosenMic(wanted) {
      if (!wanted) return null;
      const inputs = (await navigator.mediaDevices.enumerateDevices()).filter((d) => d.kind === "audioinput");
      return inputs.find((d) => d.label === wanted.name)
        || (wanted.builtIn && inputs.find((d) => /iphone|ipad|built-in/i.test(d.label)))
        || null;
    }

    // Goes up each time the microphone is opened or closed. Opening waits several
    // times, and a close during a wait must win, or the microphone would stay on.
    let micTurn = 0;

    async function openBrowserMic() {
      const turn = ++micTurn;
      const wanted = activeConfig && activeConfig.microphone;
      const open = async (deviceId) => {
        try {
          return await requestMic(true, deviceId);
        } catch (err) {
          log("info", "raw mic unavailable, retrying processed capture: " + String(err));
          return requestMic(false, deviceId);
        }
      };
      let device = await chosenMic(wanted);
      let stream = await open(device && device.deviceId);
      const checkStillWanted = () => {
        if (turn === micTurn) return;
        stream.getTracks().forEach((track) => track.stop());
        throw new Error("The microphone was closed while opening");
      };
      checkStillWanted();
      if (wanted && !device) {
        device = await chosenMic(wanted);
        checkStillWanted();
        if (device && device.label !== stream.getAudioTracks()[0].label) {
          stream.getTracks().forEach((track) => track.stop());
          stream = await open(device.deviceId);
          checkStillWanted();
        }
      }
      // No names here. A headset is often called after its owner.
      if (wanted) log("info", "chosen mic in use: " + (!!device && device.label === stream.getAudioTracks()[0].label));
      mediaStream = stream;
      audioCtx = new (window.AudioContext || window.webkitAudioContext)();
      if (audioCtx.state === "suspended") await audioCtx.resume();
      checkStillWanted();
      const src = audioCtx.createMediaStreamSource(mediaStream);
      resampleState = { t: 0, prev: 0, prevFiltered: 0 };
      const mute = audioCtx.createGain();
      mute.gain.value = 0;
      mute.connect(audioCtx.destination);
      let usedWorklet = false;
      if (audioCtx.audioWorklet) {
        try {
          const proc = "class P extends AudioWorkletProcessor{constructor(){super();this.r=sampleRate/16000;this.t=0;this.p=0;this.q=0;this.o=[]}process(i){const c=i[0]&&i[0][0];if(!c)return true;const r=this.r,n=c.length,x=new Float32Array(n);for(let j=0;j<n;j++){const a=j>0?c[j-1]:this.p,b=c[j],d=j+1<n?c[j+1]:c[j];x[j]=r>=2?(a+b+d)/3:b}let t=this.t;while(t<n-1){const k=Math.floor(t),f=t-k,a=k<0?this.q:x[k];this.o.push(a+(x[k+1]-a)*f);t+=r}this.t=t-n;this.p=c[n-1];this.q=x[n-1];if(this.o.length>=640){const o=Float32Array.from(this.o);this.o=[];this.port.postMessage(o,[o.buffer])}return true}}registerProcessor('tinyasr-p',P)";
          const url = URL.createObjectURL(new Blob([proc], { type: "text/javascript" }));
          await audioCtx.audioWorklet.addModule(url);
          URL.revokeObjectURL(url);
          checkStillWanted();
          workletNode = new AudioWorkletNode(audioCtx, "tinyasr-p");
          workletNode.port.onmessage = (ev) => enqueuePcm16k(ev.data);
          src.connect(workletNode);
          workletNode.connect(mute);
          usedWorklet = true;
        } catch (err) {
          log("info", "AudioWorklet unavailable, using ScriptProcessor: " + String(err));
        }
      }
      checkStillWanted();
      if (!usedWorklet) {
        procNode = audioCtx.createScriptProcessor(4096, 1, 1);
        procNode.onaudioprocess = (e) => {
          try {
            const input = e.inputBuffer.getChannelData(0);
            const copy = new Float32Array(input.length);
            copy.set(input);
            enqueuePcm16k(downsampleChunk(copy, audioCtx.sampleRate));
          } catch (err) {
            log("error", "audio process failed: " + String(err));
          }
        };
        src.connect(procNode);
        procNode.connect(mute);
      }
      if (audioCtx.state === "suspended") await audioCtx.resume();
      checkStillWanted();
      log("info", "browser mic " + audioCtx.sampleRate + " Hz " + (usedWorklet ? "worklet" : "script"));
    }

    function closeBrowserMic() {
      micTurn += 1;
      if (workletNode) { workletNode.port.onmessage = null; workletNode.disconnect(); workletNode = null; }
      if (procNode) { procNode.disconnect(); procNode.onaudioprocess = null; procNode = null; }
      if (mediaStream) { mediaStream.getTracks().forEach(t => t.stop()); mediaStream = null; }
      if (audioCtx) { audioCtx.close(); audioCtx = null; }
    }

    let starting = Promise.resolve(true);
    let micOpen = Promise.resolve();
    window.tinyasrStart = (cfg) => { starting = startSession(cfg); };

    async function startSession(cfg) {
      log("info", "tinyasrStart " + (cfg && cfg.packID ? cfg.packID : "") + "/" + (cfg && cfg.lang ? cfg.lang : ""));
      try {
        closeBrowserMic();
        activeConfig = cfg;
        paraWords = [];
        collectedChunks = [];
        heardChunks = [];
        recordedChunks = [];
        pcmQueue = [];
        drainWaiters = [];
        heardSamples = 0;
        autoDetectPending = !!cfg.autoDetect;
        detecting = false;
        draining = false;
        lidStep = 0;
        lidNextAt = 0;
        lidAgreed = 0;
        lidConfirmed = false;
        lastEou = null;
        firstPcmLogged = false;
        lastLevelPost = 0;
        emitLive = true;
        resampleState = { t: 0, prev: 0, prevFiltered: 0 };
        running = true;
        if (sessionPtr) { ex.tinyasr_session_free(sessionPtr); sessionPtr = 0; }

        // The microphone goes first. Until there is a session, drainQueue keeps
        // what it hears in collectedChunks, so the first words are not lost.
        micOpen = cfg.skipMic ? Promise.resolve() : openBrowserMic();
        micOpen.then(() => postFrom(cfg, { type: "capturing" }), () => {});

        if (!(await booted)) throw new Error("The speech engine could not start");
        await ensureModelLoaded(cfg.file, cfg.packID);
        openSession(cfg.lang);
        flushCollected();
        await micOpen;
        return true;
      } catch (err) {
        running = false;
        closeBrowserMic();
        log("error", "tinyasrStart failed: " + String(err));
        postFrom(cfg, { type: "error", message: String(err) });
        return false;
      }
    }

    window.tinyasrStop = async () => {
      const stopping = activeConfig;
      emitLive = false;
      try {
        // Closing before it has opened would leave the microphone on.
        await micOpen.catch(() => {});
        closeBrowserMic();
        // A failed start has already reported its error.
        if (!(await starting)) return;
        await waitForDrain();
        if (detecting) {
          const started = Date.now();
          while (detecting && Date.now() - started < 2500) {
            await new Promise((resolve) => setTimeout(resolve, 20));
          }
        }
        running = false;
        if (pcmQueue.length) {
          collectedChunks.push(mergeChunks(pcmQueue));
          pcmQueue = [];
        }
        if (autoDetectPending) await maybeCheckLanguage(true);
        if (sessionPtr) finishLiveSession();
        else await decodeRecording();
        if (!joinWords(paraWords) && recordedChunks.length) await decodeRecording();
      } catch (err) {
        running = false;
        postFrom(stopping, { type: "error", message: String(err) });
      }
      running = false;
      emitLive = true;
      postFrom(stopping, {
        type: "stopped",
        text: joinWords(paraWords),
        lang: stopping && stopping.lang,
        eou: lastEou,
        words: paraWords,
      });
    };
    </script>
    </body>
    </html>
    """
}
