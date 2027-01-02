import XCTest
@testable import Oakenkey

final class LanguageCatalogTests: XCTestCase {
    private func packs(_ ids: String...) -> [LanguagePack] {
        LanguageCatalog.allPacks.filter { ids.contains($0.id) }
    }

    private func served(_ ids: String...) -> [String: String] {
        let choices = LanguageCatalog.choices(in: LanguageCatalog.allPacks.filter { ids.contains($0.id) })
        return Dictionary(uniqueKeysWithValues: choices.map { ($0.code, $0.pack.id) })
    }

    func testOldPackKeepsEnglishUntilTheNewOneIsHere() {
        XCTAssertEqual(served("en-ru-uk"), ["en": "en-ru-uk", "ru": "en-ru-uk", "uk": "en-ru-uk"])
    }

    func testNewEnglishPackReplacesOnlyEnglish() {
        XCTAssertEqual(served("en", "en-ru-uk"), [
            "en-US": "en", "en-CA": "en", "en-GB": "en", "en-AU": "en",
            "ru": "en-ru-uk", "uk": "en-ru-uk",
        ])
    }

    /// The engine gets these as dictionary keys, and a repeated one would crash it.
    func testEveryCodeIsServedOnce() {
        let codes = LanguageCatalog.choices(in: LanguageCatalog.allPacks).map(\.code)
        XCTAssertFalse(codes.isEmpty)
        XCTAssertEqual(codes.count, Set(codes).count)
        XCTAssertEqual(served("bn", "gu-bn-pa-si-or-as")["bn"], "bn")
    }

    func testSavedCodeFollowsThePack() {
        let new = LanguageCatalog.choices(in: packs("en", "en-ru-uk"))
        let old = LanguageCatalog.choices(in: packs("en-ru-uk"))
        XCTAssertEqual(LanguageCatalog.choice(for: "en", in: new, region: "GB")?.code, "en-GB")
        XCTAssertEqual(LanguageCatalog.choice(for: "en", in: new, region: "IN")?.code, "en-GB")
        XCTAssertEqual(LanguageCatalog.choice(for: "en", in: new, region: "US")?.code, "en-US")
        XCTAssertEqual(LanguageCatalog.choice(for: "en", in: new, region: "AU")?.code, "en-AU")
        XCTAssertEqual(LanguageCatalog.choice(for: "en", in: new, region: nil)?.code, "en-US")
        XCTAssertEqual(LanguageCatalog.choice(for: "en-US", in: new, region: "GB")?.code, "en-US")
        XCTAssertEqual(LanguageCatalog.choice(for: "en-GB", in: old, region: "GB")?.code, "en")
        XCTAssertEqual(LanguageCatalog.choice(for: "ru", in: new, region: "GB")?.pack.id, "en-ru-uk")
        XCTAssertNil(LanguageCatalog.choice(for: "fr", in: new, region: "GB"))
    }

    func testDetectionGetsOneCodePerLanguage() {
        func codes(_ ids: String..., current: String? = nil) -> [String] {
            let choices = LanguageCatalog.choices(in: LanguageCatalog.allPacks.filter { ids.contains($0.id) })
            return LanguageCatalog.detectable(choices, current: current, region: "GB").map(\.code)
        }
        XCTAssertEqual(codes("en"), ["en-GB"])
        XCTAssertEqual(codes("en", "en-ru-uk"), ["en-GB", "ru", "uk"])
        XCTAssertEqual(codes("en", "en-ru-uk", current: "en-US"), ["en-US", "ru", "uk"])
        XCTAssertEqual(codes("uz"), ["uz-Latn"])
        XCTAssertEqual(codes("uz", current: "uz-Cyrl"), ["uz-Cyrl"])
        XCTAssertEqual(codes("ku"), ["ku-Kurmanji", "ku-Sorani"])
    }
}
