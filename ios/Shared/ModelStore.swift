import Foundation
import Combine

@MainActor
final class ModelStore: NSObject, ObservableObject {
    static let shared = ModelStore()
    static let appGroupID = "group.com.jasonpraful.oakenkey"

    @Published private(set) var downloadedPackIDs: Set<String> = []
    @Published private(set) var activeDownloads: [String: Double] = [:]
    @Published private(set) var isDownloadingAll: Bool = false
    @Published private(set) var lastError: String?

    @Published var selectedLanguage: String {
        didSet { sharedDefaults.set(selectedLanguage, forKey: Keys.selectedLanguage) }
    }

    @Published var autoDetectEnabled: Bool {
        didSet { sharedDefaults.set(autoDetectEnabled, forKey: Keys.autoDetectEnabled) }
    }

    @Published var autoCopyToClipboard: Bool {
        didSet { sharedDefaults.set(autoCopyToClipboard, forKey: Keys.autoCopyToClipboard) }
    }

    @Published var cleanupTranscripts: Bool {
        didSet { sharedDefaults.set(cleanupTranscripts, forKey: Keys.cleanupTranscripts) }
    }

    @Published var formatLists: Bool {
        didSet { sharedDefaults.set(formatLists, forKey: Keys.formatLists) }
    }

    @Published var autocorrects: Bool {
        didSet { sharedDefaults.set(autocorrects, forKey: Keys.autocorrects) }
    }

    @Published var autocapitalizes: Bool {
        didSet { sharedDefaults.set(autocapitalizes, forKey: Keys.autocapitalizes) }
    }

    @Published var fullStopShortcut: Bool {
        didSet { sharedDefaults.set(fullStopShortcut, forKey: Keys.fullStopShortcut) }
    }

    @Published var keyHaptics: HapticStrength {
        didSet { sharedDefaults.set(keyHaptics.rawValue, forKey: Keys.keyHaptics) }
    }

    /// Everything the oak key does, including holding it to talk.
    @Published var spaceHaptics: HapticStrength {
        didSet { sharedDefaults.set(spaceHaptics.rawValue, forKey: Keys.spaceHaptics) }
    }

    @Published var dictationStyle: DictationStyle {
        didSet { sharedDefaults.set(dictationStyle.rawValue, forKey: Keys.dictationStyle) }
    }

    /// Nil lets iOS choose.
    @Published var microphone: Microphone? {
        didSet { sharedDefaults.set(microphone.flatMap { try? JSONEncoder().encode($0) }, forKey: Keys.microphone) }
    }

    @Published var showsSuggestions: Bool {
        didSet { sharedDefaults.set(showsSuggestions, forKey: Keys.showsSuggestions) }
    }

    /// Offers the name, email and address from My Details in forms.
    @Published var suggestsDetails: Bool {
        didSet { sharedDefaults.set(suggestsDetails, forKey: Keys.suggestsDetails) }
    }

    @Published var usesTextReplacements: Bool {
        didSet { sharedDefaults.set(usesTextReplacements, forKey: Keys.usesTextReplacements) }
    }

    @Published var swipesToType: Bool {
        didSet { sharedDefaults.set(swipesToType, forKey: Keys.swipesToType) }
    }

    @Published private(set) var lastDetectedLanguage: String?

    private enum Keys {
        static let selectedLanguage = "tinyasr.selectedLanguage"
        static let autoDetectEnabled = "tinyasr.autoDetectEnabled"
        static let autoCopyToClipboard = "tinyasr.autoCopyToClipboard"
        static let cleanupTranscripts = "tinyasr.cleanupTranscripts"
        static let formatLists = "tinyasr.formatLists"
        static let autocorrects = "oakenkey.autocorrects"
        static let autocapitalizes = "oakenkey.autocapitalizes"
        static let fullStopShortcut = "oakenkey.fullStopShortcut"
        static let dictationStyle = "oakenkey.dictationStyle"
        static let microphone = "oakenkey.microphone"
        static let showsSuggestions = "oakenkey.showsSuggestions"
        static let suggestsDetails = "oakenkey.suggestsDetails"
        static let usesTextReplacements = "oakenkey.usesTextReplacements"
        static let swipesToType = "oakenkey.swipesToType"
        static let keyHaptics = "oakenkey.keyHaptics"
        static let spaceHaptics = "oakenkey.spaceHaptics"
        static let lastDetectedLanguage = "tinyasr.lastDetectedLanguage"
    }

    let sharedDefaults: UserDefaults
    private var downloadTasks: [String: URLSessionDownloadTask] = [:]
    private var downloadAllTask: Task<Void, Never>?
    private lazy var urlSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    override init() {
        let defaults = UserDefaults(suiteName: Self.appGroupID) ?? .standard
        self.sharedDefaults = defaults
        self.selectedLanguage = defaults.string(forKey: Keys.selectedLanguage) ?? "auto"
        self.autoDetectEnabled = defaults.object(forKey: Keys.autoDetectEnabled) as? Bool ?? true
        self.autoCopyToClipboard = defaults.object(forKey: Keys.autoCopyToClipboard) as? Bool ?? true
        self.cleanupTranscripts = defaults.object(forKey: Keys.cleanupTranscripts) as? Bool ?? false
        self.formatLists = defaults.object(forKey: Keys.formatLists) as? Bool ?? true
        self.autocorrects = defaults.object(forKey: Keys.autocorrects) as? Bool ?? true
        self.autocapitalizes = defaults.object(forKey: Keys.autocapitalizes) as? Bool ?? true
        self.fullStopShortcut = defaults.object(forKey: Keys.fullStopShortcut) as? Bool ?? true
        self.dictationStyle = Self.style(defaults)
        self.microphone = Self.storedMicrophone(defaults)
        self.showsSuggestions = defaults.object(forKey: Keys.showsSuggestions) as? Bool ?? true
        self.suggestsDetails = defaults.object(forKey: Keys.suggestsDetails) as? Bool ?? true
        self.usesTextReplacements = defaults.object(forKey: Keys.usesTextReplacements) as? Bool ?? true
        self.swipesToType = defaults.object(forKey: Keys.swipesToType) as? Bool ?? true
        self.keyHaptics = Self.strength(defaults, Keys.keyHaptics, default: .light)
        self.spaceHaptics = Self.strength(defaults, Keys.spaceHaptics, default: .medium)
        self.lastDetectedLanguage = defaults.string(forKey: Keys.lastDetectedLanguage)
        super.init()
        refreshDownloadedPacks()
    }

    /// The keyboard can stay alive while settings change in the app.
    func reloadSettings() {
        func flag(_ key: String, default value: Bool) -> Bool { sharedDefaults.object(forKey: key) as? Bool ?? value }
        selectedLanguage = sharedDefaults.string(forKey: Keys.selectedLanguage) ?? "auto"
        autoDetectEnabled = flag(Keys.autoDetectEnabled, default: true)
        autoCopyToClipboard = flag(Keys.autoCopyToClipboard, default: true)
        cleanupTranscripts = flag(Keys.cleanupTranscripts, default: false)
        formatLists = flag(Keys.formatLists, default: true)
        fullStopShortcut = flag(Keys.fullStopShortcut, default: true)
        autocapitalizes = flag(Keys.autocapitalizes, default: true)
        autocorrects = flag(Keys.autocorrects, default: true)
        dictationStyle = Self.style(sharedDefaults)
        microphone = Self.storedMicrophone(sharedDefaults)
        showsSuggestions = flag(Keys.showsSuggestions, default: true)
        suggestsDetails = flag(Keys.suggestsDetails, default: true)
        usesTextReplacements = flag(Keys.usesTextReplacements, default: true)
        swipesToType = flag(Keys.swipesToType, default: true)
        keyHaptics = Self.strength(sharedDefaults, Keys.keyHaptics, default: .light)
        spaceHaptics = Self.strength(sharedDefaults, Keys.spaceHaptics, default: .medium)
        matchSelectionToPacks()
    }

    private static func storedMicrophone(_ defaults: UserDefaults) -> Microphone? {
        defaults.data(forKey: Keys.microphone).flatMap { try? JSONDecoder().decode(Microphone.self, from: $0) }
    }

    private static func style(_ defaults: UserDefaults) -> DictationStyle {
        defaults.string(forKey: Keys.dictationStyle).flatMap(DictationStyle.init) ?? .formal
    }

    private static func strength(_ defaults: UserDefaults, _ key: String, default value: HapticStrength) -> HapticStrength {
        defaults.string(forKey: key).flatMap(HapticStrength.init) ?? value
    }

    var modelsDirectory: URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupID)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("TinyASRModels", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    func localURL(for pack: LanguagePack) -> URL {
        modelsDirectory.appendingPathComponent(pack.file)
    }

    func isDownloaded(_ pack: LanguagePack) -> Bool {
        downloadedPackIDs.contains(pack.id)
    }

    func refreshDownloadedPacks() {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(atPath: modelsDirectory.path)) ?? []
        let fileSet = Set(files)
        downloadedPackIDs = Set(
            LanguageCatalog.allPacks
                .filter { fileSet.contains($0.file) }
                .map(\.id)
        )
        matchSelectionToPacks()
    }

    /// "en" becomes "en-GB" once the new English pack is here, and goes back if it
    /// is deleted. Otherwise the language menus would show nothing as chosen.
    private func matchSelectionToPacks() {
        guard selectedLanguage != "auto", let match = choice(for: selectedLanguage)?.code,
              match != selectedLanguage else { return }
        selectedLanguage = match
    }

    var downloadedPacks: [LanguagePack] {
        LanguageCatalog.allPacks.filter { downloadedPackIDs.contains($0.id) }
    }

    /// Every language that can be dictated now, with the pack it runs on.
    var languageChoices: [LanguageCatalog.Choice] {
        LanguageCatalog.choices(in: downloadedPacks)
    }

    func detectableLanguages(current: String) -> [LanguageCatalog.Choice] {
        LanguageCatalog.detectable(languageChoices, current: current, region: Self.region)
    }

    /// A newer pack for a language that an older downloaded pack serves now.
    var betterPack: LanguagePack? {
        let current = languageChoices
        return LanguageCatalog.choices(in: LanguageCatalog.allPacks).first { newest in
            current.contains {
                $0.pack.version < newest.pack.version
                    && LanguageCatalog.baseCode($0.code) == LanguageCatalog.baseCode(newest.code)
            }
        }?.pack
    }

    private static var region: String? { Locale.current.region?.identifier }

    private func choice(for code: String) -> LanguageCatalog.Choice? {
        LanguageCatalog.choice(for: code, in: languageChoices, region: Self.region)
    }

    /// The first language the pack serves, in the spelling of this region.
    func selectLanguage(of pack: LanguagePack) {
        guard let first = languageChoices.first(where: { $0.pack.id == pack.id })?.code,
              let match = choice(for: LanguageCatalog.baseCode(first)) else { return }
        selectedLanguage = match.code
    }

    func rememberDetectedLanguage(_ code: String) {
        lastDetectedLanguage = code
        sharedDefaults.set(code, forKey: Keys.lastDetectedLanguage)
    }

    var availablePacks: [LanguagePack] {
        LanguageCatalog.allPacks.filter { !downloadedPackIDs.contains($0.id) }
    }

    var totalDownloadedMB: Double {
        downloadedPacks.reduce(0) { $0 + $1.sizeMB }
    }

    /// Resolves the best pack and language code to run right now, based on user selection and downloaded packs.
    func resolvedPackAndLanguage() -> (pack: LanguagePack, lang: String)? {
        refreshDownloadedPacks()
        let wanted = selectedLanguage == "auto" ? lastDetectedLanguage : selectedLanguage
        if let match = wanted.flatMap(choice(for:)) ?? choice(for: "en") {
            return (match.pack, match.code)
        }
        if let first = downloadedPacks.first {
            return (first, first.primaryCode)
        }
        return nil
    }

    func download(_ pack: LanguagePack) {
        guard !isDownloaded(pack), downloadTasks[pack.id] == nil else { return }
        guard let url = URL(string: pack.url) else { return }
        lastError = nil
        activeDownloads[pack.id] = 0.01
        let task = urlSession.downloadTask(with: url)
        task.taskDescription = pack.id
        downloadTasks[pack.id] = task
        task.resume()
    }

    func cancelDownload(_ pack: LanguagePack) {
        downloadTasks[pack.id]?.cancel()
        downloadTasks.removeValue(forKey: pack.id)
        activeDownloads.removeValue(forKey: pack.id)
    }

    func delete(_ pack: LanguagePack) {
        cancelDownload(pack)
        try? FileManager.default.removeItem(at: localURL(for: pack))
        refreshDownloadedPacks()
    }

    func downloadAllPacks() {
        guard !isDownloadingAll else { return }
        let remaining = availablePacks
        guard !remaining.isEmpty else { return }
        isDownloadingAll = true
        lastError = nil

        downloadAllTask = Task { [weak self] in
            guard let self else { return }
            for pack in remaining {
                if Task.isCancelled { break }
                if self.isDownloaded(pack) { continue }
                await self.downloadAndWait(pack)
            }
            self.isDownloadingAll = false
        }
    }

    func cancelDownloadAll() {
        downloadAllTask?.cancel()
        downloadAllTask = nil
        for (_, task) in downloadTasks { task.cancel() }
        downloadTasks.removeAll()
        activeDownloads.removeAll()
        isDownloadingAll = false
    }

    private func downloadAndWait(_ pack: LanguagePack) async {
        download(pack)
        while activeDownloads[pack.id] != nil && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }
}

extension ModelStore: URLSessionDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let packID = downloadTask.taskDescription else { return }
        let progress: Double
        if totalBytesExpectedToWrite > 0 {
            progress = min(0.95, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
        } else {
            progress = 0.25
        }
        Task { @MainActor in
            self.activeDownloads[packID] = progress
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let packID = downloadTask.taskDescription,
              let pack = LanguageCatalog.pack(id: packID) else { return }

        let tempGz = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(packID)-\(UUID().uuidString).tzf.gz")
        let tempOut = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(packID)-\(UUID().uuidString).tzf")

        do {
            try FileManager.default.moveItem(at: location, to: tempGz)
            defer {
                try? FileManager.default.removeItem(at: tempGz)
                try? FileManager.default.removeItem(at: tempOut)
            }
            try GzipDecompressor.decompressFile(at: tempGz, to: tempOut)

            let finalURL = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupID)?
                .appendingPathComponent("TinyASRModels", isDirectory: true)
                .appendingPathComponent(pack.file)
                ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                    .appendingPathComponent("TinyASRModels", isDirectory: true)
                    .appendingPathComponent(pack.file)

            try FileManager.default.createDirectory(
                at: finalURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if FileManager.default.fileExists(atPath: finalURL.path) {
                try FileManager.default.removeItem(at: finalURL)
            }
            try FileManager.default.moveItem(at: tempOut, to: finalURL)

            Task { @MainActor in
                self.downloadTasks.removeValue(forKey: packID)
                self.activeDownloads.removeValue(forKey: packID)
                self.refreshDownloadedPacks()
            }
        } catch {
            Task { @MainActor in
                self.downloadTasks.removeValue(forKey: packID)
                self.activeDownloads.removeValue(forKey: packID)
                self.lastError = "Download failed for \(pack.name): \(error.localizedDescription)"
            }
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let error, let packID = task.taskDescription else { return }
        if (error as NSError).code == NSURLErrorCancelled { return }
        Task { @MainActor in
            self.downloadTasks.removeValue(forKey: packID)
            self.activeDownloads.removeValue(forKey: packID)
            self.lastError = error.localizedDescription
        }
    }
}
