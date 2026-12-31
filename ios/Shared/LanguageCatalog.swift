import Foundation

struct LanguagePack: Codable, Identifiable, Hashable {
    let id: String
    let file: String
    let gzFile: String
    let name: String
    let langs: [String]
    let sizeMB: Double
    let url: String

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

    static func pack(forLanguage code: String) -> LanguagePack? {
        let lower = code.lowercased()
        if let exact = allPacks.first(where: { $0.langs.contains(where: { $0.lowercased() == lower }) }) {
            return exact
        }
        let base = baseCode(lower)
        return allPacks.first(where: { $0.langs.contains(where: { baseCode($0).lowercased() == base }) })
    }

    static func pack(id: String) -> LanguagePack? {
        allPacks.first { $0.id == id }
    }

    static func baseCode(_ code: String) -> String {
        code.split(separator: "-").first.map(String.init) ?? code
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
