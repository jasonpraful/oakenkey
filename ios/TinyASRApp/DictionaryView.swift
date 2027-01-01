import SwiftUI

/// Names and words the recognizer gets wrong.
struct DictionaryView: View {
    @ObservedObject private var dictionary = PersonalDictionary.shared
    @State private var editing: DictionaryEntry?
    @State private var didForget = false

    var body: some View {
        List {
            Section {
                ForEach(dictionary.entries) { entry in
                    Button { editing = entry } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.word)
                            if !entry.heardAs.isEmpty {
                                Text("Also heard as " + entry.heardAs.joined(separator: ", "))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .tint(.primary)
                }
                .onDelete { offsets in
                    offsets.map { dictionary.entries[$0] }.forEach(dictionary.delete)
                }
                Button { editing = DictionaryEntry(word: "") } label: {
                    Label("Add Word", systemImage: "plus")
                }
            } footer: {
                Text("Add names and words Oakenkey gets wrong. It listens for them, and when it hears something that isn’t a real word but sounds close, it writes yours instead. The list stays on this device.")
            }
            Section {
                Button("Forget Undone Corrections", role: .destructive) {
                    RejectedCorrections.clear()
                    didForget = true
                }
                .disabled(didForget)
            } footer: {
                Text("When you undo a correction, Oakenkey stops correcting that word. This starts over.")
            }
        }
        .navigationTitle("Dictionary")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: dictionary.reload)
        .sheet(item: $editing) { DictionaryEntryEditor(entry: $0) }
    }
}

private struct DictionaryEntryEditor: View {
    @State var entry: DictionaryEntry
    @State private var heardAs = ""
    @Environment(\.dismiss) private var dismiss
    @FocusState private var wordFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Siobhan", text: $entry.word)
                        .focused($wordFocused)
                } header: {
                    Text("Word")
                } footer: {
                    Text("Write it exactly as it should appear.")
                }
                Section {
                    TextField("Shivon, chevron", text: $heardAs, axis: .vertical)
                        .textInputAutocapitalization(.never)
                } header: {
                    Text("Also Heard As (Optional)")
                } footer: {
                    Text("Close matches are found automatically. If it keeps writing something else, add that here with commas between. These are always replaced, even when they are real words.")
                }
            }
            .autocorrectionDisabled()
            .navigationTitle(entry.word.isEmpty ? "New Word" : entry.word)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        entry.heardAs = heardAs.split(whereSeparator: { ",\n".contains($0) }).map(String.init)
                        PersonalDictionary.shared.save(entry)
                        dismiss()
                    }
                    .disabled(entry.word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                heardAs = entry.heardAs.joined(separator: ", ")
                wordFocused = entry.word.isEmpty
            }
        }
    }
}
