import SwiftUI

/// The name, email and address the keyboard offers in forms.
struct MyDetailsView: View {
    @EnvironmentObject private var store: ModelStore
    @ObservedObject private var saved = MyDetailsStore.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var details = MyDetailsStore.shared.details
    @State private var confirmingDelete = false

    var body: some View {
        Form {
            Section {
                Toggle("Suggest in Forms", isOn: $store.suggestsDetails)
            } footer: {
                Text("When a form asks for your name, email, phone or address, Oakenkey offers what you save here above the keys. Some apps and websites don’t say what a field is for, so it won’t appear everywhere.")
            }
            Section {
                field("First Name", \.firstName, .givenName)
                field("Last Name", \.lastName, .familyName)
                field("Company", \.company, .organizationName)
            } header: {
                Text("Name")
            }
            Section {
                field("Email", \.email, .emailAddress, keyboard: .emailAddress)
                field("Other Email", \.otherEmail, .emailAddress, keyboard: .emailAddress)
                field("Phone", \.phone, .telephoneNumber, keyboard: .phonePad)
            } header: {
                Text("Contact")
            }
            Section {
                field("Street", \.street, .streetAddressLine1)
                field("Apartment or Floor", \.streetLine2, .streetAddressLine2)
                field("City", \.city, .addressCity)
                field("State or County", \.state, .addressState)
                field("Postcode", \.postalCode, .postalCode)
                field("Country", \.country, .countryName)
            } header: {
                Text("Address")
            } footer: {
                Text("Kept only on this device and left out of backups. Oakenkey never reads your contacts. Don’t save passwords or card numbers here.")
            }
            if !details.isEmpty {
                Section {
                    Button("Delete My Details", role: .destructive) { confirmingDelete = true }
                        .confirmationDialog("Delete everything saved here?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                            Button("Delete My Details", role: .destructive) { details = MyDetails() }
                        }
                }
            }
        }
        .navigationTitle("My Details")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: details) { _, new in saved.save(new) }
        .onAppear(perform: load)
        .onChange(of: scenePhase) { _, phase in if phase == .active { load() } }
    }

    private func load() {
        saved.reload()
        details = saved.details
    }

    private func field(
        _ title: String, _ path: WritableKeyPath<MyDetails, String>, _ type: UITextContentType, keyboard: UIKeyboardType = .default
    ) -> some View {
        LabeledContent(title) {
            TextField(title, text: $details[dynamicMember: path], prompt: Text("Not set"))
                .textContentType(type)
                .keyboardType(keyboard)
                .textInputAutocapitalization(keyboard == .emailAddress ? .never : .words)
                .autocorrectionDisabled()
                .multilineTextAlignment(.trailing)
        }
    }
}
