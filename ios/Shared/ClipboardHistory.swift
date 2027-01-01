import Foundation
import UIKit

/// Recent dictations and copied text, kept only on this device.
///
/// iOS does not tell a keyboard about copies made while it is closed, and may ask
/// the user before text copied in another app is read. So the system clipboard is
/// only read on a tap of Paste, unless the user chose to save from all apps. Then
/// it is read when the keyboard opens and while it stays open.
@MainActor
final class ClipboardHistory: ObservableObject {
    struct Item: Codable, Identifiable, Equatable {
        enum Source: String, Codable { case dictation, clipboard }

        var id = UUID()
        let text: String
        var source: Source
        var date: Date
        var isPinned = false
    }

    /// What is saved.
    enum Scope: String, CaseIterable, Identifiable {
        case off, dictations, everything

        var id: Self { self }
        var name: String {
            switch self {
            case .off: return "Off"
            case .dictations: return "Dictations Only"
            case .everything: return "All Apps"
            }
        }
    }

    static let maxUnpinned = 20
    static let defaultLifetime: TimeInterval = 24 * 60 * 60
    private static let maxCharacters = 20_000

    static let shared = ClipboardHistory(
        directory: FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ModelStore.appGroupID),
        defaults: UserDefaults(suiteName: ModelStore.appGroupID) ?? .standard,
        pasteboard: .general,
        isLocked: {
            deviceIsLocked(
                FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ModelStore.appGroupID)
            )
        }
    )

    @Published private(set) var items: [Item] = []
    @Published var scope: Scope {
        didSet {
            defaults.set(scope.rawValue, forKey: Keys.scope)
            if scope == .off { clear() }
        }
    }

    var isEnabled: Bool { scope != .off }

    /// How long an item that is not pinned is kept. Shortening it deletes at once.
    @Published var lifetime: TimeInterval {
        didSet {
            defaults.set(lifetime, forKey: Keys.lifetime)
            reload()
        }
    }

    /// Such as "1 day" or "30 minutes".
    var lifetimeText: String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = [.day, .hour, .minute]
        return formatter.string(from: lifetime) ?? ""
    }

    private enum Keys {
        static let lifetime = "oakenkey.clipboardLifetime"
        static let scope = "oakenkey.clipboardScope"
        static let triedChange = "oakenkey.triedPasteboardChange"
        /// From before there was a choice. Only read.
        static let enabled = "oakenkey.clipboardHistoryEnabled"
        static let seenChange = "oakenkey.seenPasteboardChange"
    }

    private let fileURL: URL?
    private let defaults: UserDefaults
    private let pasteboard: UIPasteboard
    private let now: () -> Date
    private let checkLocked: () -> Bool
    /// What Paste inserts when nothing newer was copied. Kept apart from `items`
    /// so Paste still works with history turned off.
    private var latestText: String? { didSet { latestDate = now() } }
    private var latestDate = Date.distantPast

    init(
        directory: URL?, defaults: UserDefaults, pasteboard: UIPasteboard,
        now: @escaping () -> Date = Date.init, isLocked: @escaping () -> Bool = { false }
    ) {
        self.checkLocked = isLocked
        self.fileURL = directory?.appendingPathComponent("clipboard-history.json")
        self.defaults = defaults
        self.pasteboard = pasteboard
        self.now = now
        self.scope = Self.storedScope(defaults)
        self.lifetime = Self.storedLifetime(defaults)
        reload()
    }

    /// The app and the keyboard are separate processes, so each rereads the file
    /// before showing or changing it.
    func reload() {
        adoptStoredScope()
        let storedLifetime = Self.storedLifetime(defaults)
        if storedLifetime != lifetime { lifetime = storedLifetime }
        guard !isLocked else {
            // Forget it in memory only. The file is unreadable now, not empty.
            items = []
            latestText = nil
            return
        }
        if latestText != nil, now().timeIntervalSince(latestDate) >= lifetime { latestText = nil }
        let stored = load()
        items = pruned(stored)
        if items != stored { save() }
        // It was deleted, cleared or expired, possibly from the other process.
        if isEnabled, let latestText, latestText.count <= Self.maxCharacters,
           !items.contains(where: { $0.text == latestText }) {
            self.latestText = nil
        }
    }

    /// The choice can change in the app while the keyboard is open. Call before
    /// reading or saving anything, so an old choice is never acted on.
    private func adoptStoredScope() {
        let stored = Self.storedScope(defaults)
        if stored != scope { scope = stored }
    }

    private static func storedScope(_ defaults: UserDefaults) -> Scope {
        if let scope = defaults.string(forKey: Keys.scope).flatMap(Scope.init) { return scope }
        return defaults.object(forKey: Keys.enabled) as? Bool == false ? .off : .dictations
    }

    private static func storedLifetime(_ defaults: UserDefaults) -> TimeInterval {
        let stored = defaults.double(forKey: Keys.lifetime)
        return stored > 0 ? stored : defaultLifetime
    }

    // MARK: - Lock screen

    /// A keyboard can be asked for over the lock screen, such as in a notification
    /// reply. Nothing kept here may be shown or pasted there.
    var isLocked: Bool { checkLocked() }

    /// Extensions have no API for this, so try to read a file iOS seals while locked.
    private static func deviceIsLocked(_ directory: URL?) -> Bool {
        guard let library = directory?.appendingPathComponent("Library") else { return false }
        let probe = library.appendingPathComponent("lock-probe")
        if (try? Data(contentsOf: probe)) != nil { return false }
        if FileManager.default.fileExists(atPath: probe.path) { return true }
        try? FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        return (try? Data([1]).write(to: probe, options: .completeFileProtection)) == nil
    }

    // MARK: - Recording

    func recordDictation(_ text: String, alsoCopy: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if alsoCopy { pasteboard.string = text }
        markPasteboardSeen()
        guard !isLocked else { return }
        latestText = text
        add(text, source: .dictation)
    }

    /// Call after writing to the pasteboard ourselves, so it is not taken for a new copy.
    func markPasteboardSeen() {
        defaults.set(pasteboard.changeCount, forKey: Keys.seenChange)
    }

    // MARK: - Pasting

    /// Whichever is newer: the last dictation, or text copied since then.
    func textToPaste() -> String? {
        guard !isLocked else { return nil }
        reload()
        // A copy that is not kept stays unseen, so Paste goes on offering it.
        if hasNewCopy, pasteboard.hasStrings, scope != .everything || isConcealed { return pasteboard.string }
        importNewCopy()
        if let latestText { return latestText }
        if let newest = items.max(by: { $0.date < $1.date }) { return newest.text }
        return pasteboard.hasStrings ? pasteboard.string : nil
    }

    enum PastePreview: Equatable {
        case text(String)
        /// Something was copied elsewhere. Showing its text would mean reading it,
        /// which can make iOS ask the user for permission.
        case copied
        case nothing
    }

    /// What `textToPaste()` would insert, without reading the clipboard. Asking iOS
    /// about the clipboard can block, for example while it syncs with a Mac, so
    /// that part stays off the main thread and away from the keys.
    func pastePreview() async -> PastePreview {
        let pasteboard = pasteboard
        let (changeCount, hasStrings) = await Task.detached {
            (pasteboard.changeCount, pasteboard.hasStrings)
        }.value
        guard !isLocked else { return .nothing }
        // Items can run out while the keyboard is open.
        let cutoff = now().addingTimeInterval(-lifetime)
        if (latestText != nil && latestDate <= cutoff) || items.contains(where: { !$0.isPinned && $0.date <= cutoff }) {
            reload()
        }
        let hasNewCopy = defaults.object(forKey: Keys.seenChange) as? Int != changeCount
        if hasNewCopy, hasStrings { return .copied }
        if let text = latestText ?? items.max(by: { $0.date < $1.date })?.text {
            // One line is shown, so a long copy need not be laid out in full.
            return .text(String(text.prefix(80)).replacingOccurrences(of: "\n", with: " "))
        }
        return hasStrings ? .copied : .nothing
    }

    private var hasNewCopy: Bool {
        defaults.object(forKey: Keys.seenChange) as? Int != pasteboard.changeCount
    }

    /// Password managers that follow nspasteboard.org mark what must not be kept.
    private var isConcealed: Bool {
        pasteboard.contains(pasteboardTypes: [
            "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
        ])
    }

    /// Saves a new copy without being asked. Call while the keyboard is open. Each
    /// copy is tried once, so someone who says no to iOS is not asked again.
    func importQuietly() async {
        adoptStoredScope()
        guard scope == .everything, !isLocked else { return }
        let pasteboard = pasteboard
        let seen = [Keys.seenChange, Keys.triedChange].map { defaults.object(forKey: $0) as? Int }
        let changeCount = await Task.detached { pasteboard.changeCount }.value
        guard !seen.contains(changeCount) else { return }
        defaults.set(changeCount, forKey: Keys.triedChange)
        guard !isConcealed else { return }
        adoptStoredScope()
        guard scope == .everything else { return }
        // iOS can hold this up while it asks the user.
        let text = await Task.detached { pasteboard.hasStrings ? pasteboard.string : nil }.value
        adoptStoredScope()
        guard let text, pasteboard.changeCount == changeCount, scope == .everything, !isLocked else { return }
        keep(text)
    }

    /// Adds text copied elsewhere since the last look.
    func importNewCopy() {
        // A concealed copy stays unseen, so Paste still offers it without keeping it.
        adoptStoredScope()
        guard scope == .everything, hasNewCopy, !isLocked, !isConcealed else { return }
        guard pasteboard.hasStrings else {
            // An image or file was copied. There is no text to offer from it.
            markPasteboardSeen()
            return
        }
        // nil means the user declined the system prompt. Leave it unseen so the
        // next tap can ask again.
        guard let text = pasteboard.string else { return }
        keep(text)
    }

    private func keep(_ text: String) {
        markPasteboardSeen()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        latestText = text
        add(text, source: .clipboard)
    }

    // MARK: - Editing

    func togglePin(_ item: Item) {
        update { items in
            guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
            items[index].isPinned.toggle()
        }
    }

    func delete(_ item: Item) {
        if latestText == item.text { latestText = nil }
        update { $0.removeAll { $0.id == item.id } }
    }

    func clear() {
        latestText = nil
        items = []
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }

    /// Pinned first, then newest.
    var sortedItems: [Item] {
        items.sorted { $0.isPinned != $1.isPinned ? $0.isPinned : $0.date > $1.date }
    }

    private func add(_ text: String, source: Item.Source) {
        adoptStoredScope()
        guard isEnabled, text.count <= Self.maxCharacters else { return }
        update { items in
            if let index = items.firstIndex(where: { $0.text == text }) {
                items[index].date = now()
                items[index].source = source
            } else {
                items.append(Item(text: text, source: source, date: now()))
            }
        }
    }

    private func update(_ change: (inout [Item]) -> Void) {
        // Saving now would replace a history that cannot be read.
        guard !isLocked else { return }
        var current = load()
        change(&current)
        items = pruned(current)
        save()
    }

    private func pruned(_ all: [Item]) -> [Item] {
        let cutoff = now().addingTimeInterval(-lifetime)
        let recent = all.filter { !$0.isPinned && $0.date > cutoff }
            .sorted { $0.date > $1.date }
            .prefix(Self.maxUnpinned)
        return all.filter(\.isPinned) + recent
    }

    // MARK: - Storage

    private func load() -> [Item] {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([Item].self, from: data)) ?? []
    }

    private func save() {
        guard var fileURL else { return }
        guard !items.isEmpty else {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtection])
        // Copied text can be private. Keep it out of iCloud and computer backups.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? fileURL.setResourceValues(values)
    }
}
