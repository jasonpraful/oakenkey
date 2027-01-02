import Foundation
import UIKit

/// What someone typed in so the keyboard can fill in forms. Never read from Contacts.
struct MyDetails: Codable, Equatable {
    var firstName = ""
    var lastName = ""
    var email = ""
    var otherEmail = ""
    var phone = ""
    var company = ""
    var street = ""
    var streetLine2 = ""
    var city = ""
    var state = ""
    var postalCode = ""
    var country = ""

    var isEmpty: Bool { self == MyDetails() }

    /// What fits a field, going by what the app or website says it is for. Passwords,
    /// sign-in codes and payment cards are never kept, so they never match.
    func values(for type: UITextContentType?, keyboard: UIKeyboardType = .default) -> [String] {
        let found: [String]
        switch type {
        case .name?: found = [fullName]
        case .givenName?: found = [firstName]
        case .familyName?: found = [lastName]
        case .emailAddress?, .username?: found = [email, otherEmail]
        case .telephoneNumber?: found = [phone]
        case .organizationName?: found = [company]
        // Websites mean only the street by this, and ask for the city separately.
        // Other forms want all of it.
        case .fullStreetAddress?: found = [joined([street, streetLine2], ", "), fullAddress]
        case .streetAddressLine1?: found = [street]
        case .streetAddressLine2?: found = [streetLine2]
        case .addressCity?: found = [city]
        case .addressState?: found = [state]
        case .addressCityAndState?: found = [joined([city, state], ", ")]
        case .postalCode?: found = [postalCode]
        case .countryName?: found = [country]
        // Many email fields only ask for the email keys.
        case nil where keyboard == .emailAddress: found = [email, otherEmail]
        default: found = []
        }
        return found.map(Self.trimmed).filter { !$0.isEmpty }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    private var fullName: String {
        var name = PersonNameComponents()
        name.givenName = Self.trimmed(firstName)
        name.familyName = Self.trimmed(lastName)
        // Puts the family name first where the script calls for it.
        return PersonNameComponentsFormatter.localizedString(from: name, style: .default)
    }

    private var fullAddress: String {
        guard !Self.trimmed(street).isEmpty else { return "" }
        return joined([street, streetLine2, city, joined([state, postalCode], " "), country], ", ")
    }

    private func joined(_ parts: [String], _ separator: String) -> String {
        parts.map(Self.trimmed).filter { !$0.isEmpty }.joined(separator: separator)
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// The app edits the details and the keyboard reads them.
@MainActor
final class MyDetailsStore: ObservableObject {
    static let shared = MyDetailsStore(
        directory: FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ModelStore.appGroupID)
    )

    @Published private(set) var details = MyDetails()
    private let fileURL: URL?

    init(directory: URL?) {
        fileURL = directory?.appendingPathComponent("my-details.json")
        reload()
    }

    /// Ends up empty while the device is locked, because iOS seals the file. That
    /// keeps an address from showing in a keyboard opened over the lock screen.
    func reload() {
        let stored = fileURL.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode(MyDetails.self, from: $0) } ?? MyDetails()
        if stored != details { details = stored }
    }

    func save(_ new: MyDetails) {
        guard var fileURL, new != details else { return }
        details = new
        guard !new.isEmpty, let data = try? JSONEncoder().encode(new) else {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtection])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? fileURL.setResourceValues(values)
    }
}
