import SwiftUI

/// Nothing changes until Save. Shortening the time deletes items, so it must not
/// happen while a wheel spins past a small number.
struct ClipboardLifetimeView: View {
    enum Unit: TimeInterval, CaseIterable, Identifiable {
        case minutes = 60, hours = 3_600, days = 86_400

        var id: Self { self }
        var name: String { String(describing: self) }
        var largest: Int {
            switch self {
            case .minutes: return 59
            case .hours: return 23
            case .days: return 30
            }
        }
    }

    let history: ClipboardHistory

    @Environment(\.dismiss) private var dismiss
    @State private var count: Int
    @State private var unit: Unit

    init(history: ClipboardHistory) {
        self.history = history
        let unit = Unit.allCases.last { history.lifetime >= $0.rawValue } ?? .minutes
        _unit = State(initialValue: unit)
        _count = State(initialValue: min(max(Int(history.lifetime / unit.rawValue), 1), unit.largest))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                HStack(spacing: 0) {
                    Picker("Number", selection: $count) {
                        ForEach(1...unit.largest, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .id(unit)
                    Picker("Unit", selection: $unit) {
                        ForEach(Unit.allCases) { unit in
                            Text(count == 1 ? String(unit.name.dropLast()) : unit.name).tag(unit)
                        }
                    }
                }
                .pickerStyle(.wheel)
                .onChange(of: unit) { _, unit in count = min(count, unit.largest) }

                Text("Dictations and copied text older than this are deleted. Pinned items stay until you unpin or delete them.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
            .navigationTitle("Delete After")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        history.lifetime = Double(count) * unit.rawValue
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.height(380)])
    }
}
