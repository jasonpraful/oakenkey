import Foundation

enum LegalCopy {
    static let privacyURL = URL(string: "https://jasonpraful.github.io/oakenkey/privacy.html")!
    static let termsURL = URL(string: "https://jasonpraful.github.io/oakenkey/terms.html")!
    static let supportURL = URL(string: "https://jasonpraful.github.io/oakenkey/support.html")!
    static let acceptanceKey = "oakenkey.acceptedLegalVersion"
    static let currentVersion = "2026-12-31"

    static let indemnity = """
    The developer does not accept any responsibility for Oakenkey. Oakenkey is provided as-is, with no warranty. To the fullest extent permitted by applicable law, the developer is not liable for anything arising from installing or using Oakenkey, including transcription errors, lost or incorrect text, device or app issues, language-pack downloads, or any other loss or damage of any kind. By continuing, you agree to these terms and you agree to indemnify and hold the developer harmless from claims arising from your use of Oakenkey.
    """

    static let affiliation = "This is an independent keyboard. Speech recognition uses TinyASR models. It is not affiliated with, endorsed by, or an official product of Telegram."
}
