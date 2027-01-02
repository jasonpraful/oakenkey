import Foundation

struct LanguagePack: Codable, Identifiable, Hashable {
    let id: String
    let file: String
    let gzFile: String
    let name: String
    let langs: [String]
    let sizeMB: Double
    let url: String
    /// The speech engine version this file needs. A higher one replaces an older
    /// pack for the languages both have.
    let version: Int

    var primaryCode: String {
        langs.first ?? id
    }
}

struct TinyASRCatalogFile: Codable {
    let version: Int
    let source: String
    let packs: [LanguagePack]
}

enum LanguageCatalog {
    static let allPacks: [LanguagePack] = {
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(TinyASRCatalogFile.self, from: data) else {
            return []
        }
        return decoded.packs
    }()

    static let totalLanguageCount: Int = {
        Set(allPacks.flatMap { $0.langs.map { baseCode($0) } }).count
    }()

    static func pack(id: String) -> LanguagePack? {
        allPacks.first { $0.id == id }
    }

    static func baseCode(_ code: String) -> String {
        code.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? code
    }

    struct Choice: Equatable {
        let code: String
        let pack: LanguagePack
    }

    /// What each language runs on, given these packs. English is in two packs, and
    /// the newer one wins. The older one still serves it until the newer is here.
    /// At the same version, the pack with more variants wins, then the first.
    static func choices(in packs: [LanguagePack]) -> [Choice] {
        var best: [String: (rank: (Int, Int), packID: String)] = [:]
        for pack in packs {
            for (base, codes) in Dictionary(grouping: pack.langs, by: { baseCode($0).lowercased() }) {
                let rank = (pack.version, codes.count)
                if let current = best[base], current.rank >= rank { continue }
                best[base] = (rank, pack.id)
            }
        }
        return packs.flatMap { pack in
            pack.langs
                .filter { best[baseCode($0).lowercased()]?.packID == pack.id }
                .map { Choice(code: $0, pack: pack) }
        }
    }

    /// The choice for a code that may come from another pack: "en" is saved on
    /// phones that now have "en-GB", and the other way round.
    static func choice(for code: String, in choices: [Choice], region: String?) -> Choice? {
        func normal(_ code: String) -> String { code.replacingOccurrences(of: "_", with: "-").lowercased() }
        if let exact = choices.first(where: { normal($0.code) == normal(code) }) { return exact }
        let variants = choices.filter { baseCode($0.code).lowercased() == baseCode(code).lowercased() }
        return preferredVariant(variants, region: region)
    }

    /// One code per language for Auto-Detect, because it cannot hear a spelling or a
    /// script. Kurdish is the exception: it does tell Sorani from Kurmanji.
    /// `current` is what dictation starts in. Hearing that language again must give
    /// the same code, or the engine would start over for nothing.
    static func detectable(_ choices: [Choice], current: String?, region: String?) -> [Choice] {
        var seen = Set<String>()
        return choices.compactMap { choice in
            let base = baseCode(choice.code).lowercased()
            if base == "ku" { return choice }
            guard seen.insert(base).inserted else { return nil }
            let variants = choices.filter { baseCode($0.code).lowercased() == base }
            return variants.first { $0.code == current } ?? preferredVariant(variants, region: region)
        }
    }

    /// English follows the spelling of the region. Everything else takes its first
    /// variant, which is the model's default.
    private static func preferredVariant(_ variants: [Choice], region: String?) -> Choice? {
        guard let first = variants.first, baseCode(first.code).lowercased() == "en", let region else { return variants.first }
        // Apart from these, English-speaking regions spell as in Britain.
        let american = ["US", "PH", "PR", "LR", "GU", "VI", "AS", "MP", "UM"]
        let wanted = ["CA", "AU"].contains(region) ? region : american.contains(region) ? "US" : "GB"
        return variants.first { $0.code.uppercased() == "EN-\(wanted)" } ?? first
    }

    static func displayName(forCode code: String) -> String {
        if code == "auto" { return "Auto-Detect" }
        let locale = Locale.current
        if let localized = locale.localizedString(forIdentifier: code), !localized.isEmpty {
            return localized
        }
        let base = baseCode(code)
        if let localized = locale.localizedString(forLanguageCode: base), !localized.isEmpty {
            return code == base ? localized : "\(localized) (\(code))"
        }
        return code.uppercased()
    }
}
