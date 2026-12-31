import SwiftUI

struct TypingKeysView: View {
    let onInsertText: (String) -> Void
    let onBackspace: () -> Void
    let onReturn: () -> Void

    @State private var page: Page = .letters
    @State private var shift: ShiftState = .off

    private enum Page {
        case letters, numbers, symbols
    }

    private enum ShiftState {
        case off, on, locked
    }

    var body: some View {
        VStack(spacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 6) {
                    ForEach(row, id: \.self) { key in
                        keyButton(key)
                    }
                }
            }

            HStack(spacing: 6) {
                Button(page == .letters ? "123" : "ABC") {
                    page = page == .letters ? .numbers : .letters
                }
                .buttonStyle(KeyButtonStyle(wide: true))

                if page == .numbers {
                    Button("#+=") { page = .symbols }
                        .buttonStyle(KeyButtonStyle(wide: true))
                } else if page == .symbols {
                    Button("123") { page = .numbers }
                        .buttonStyle(KeyButtonStyle(wide: true))
                }

                Button("space") { onInsertText(" ") }
                    .buttonStyle(KeyButtonStyle(wide: true))
                    .frame(maxWidth: .infinity)

                Button("return") { onReturn() }
                    .buttonStyle(KeyButtonStyle(wide: true))
            }
        }
        .padding(.horizontal, 6)
    }

    private var rows: [[String]] {
        switch page {
        case .letters:
            return [
                ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"],
                ["a", "s", "d", "f", "g", "h", "j", "k", "l"],
                ["shift", "z", "x", "c", "v", "b", "n", "m", "delete"],
            ]
        case .numbers:
            return [
                ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"],
                ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""],
                ["#+=", ".", ",", "?", "!", "'", "delete"],
            ]
        case .symbols:
            return [
                ["[", "]", "{", "}", "#", "%", "^", "*", "+", "="],
                ["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"],
                ["123", ".", ",", "?", "!", "'", "delete"],
            ]
        }
    }

    @ViewBuilder
    private func keyButton(_ key: String) -> some View {
        switch key {
        case "shift":
            Button {
                switch shift {
                case .off: shift = .on
                case .on: shift = .locked
                case .locked: shift = .off
                }
            } label: {
                Image(systemName: shift == .locked ? "capslock.fill" : "shift.fill")
                    .frame(maxWidth: .infinity, minHeight: 42)
            }
            .buttonStyle(KeyButtonStyle(emphasized: shift != .off))
        case "delete":
            Button(action: onBackspace) {
                Image(systemName: "delete.left")
                    .frame(maxWidth: .infinity, minHeight: 42)
            }
            .buttonStyle(KeyButtonStyle(emphasized: true))
        case "#+=":
            Button("#+=") { page = .symbols }
                .buttonStyle(KeyButtonStyle(emphasized: true))
        case "123":
            Button("123") { page = .numbers }
                .buttonStyle(KeyButtonStyle(emphasized: true))
        default:
            Button(display(key)) {
                onInsertText(display(key))
                if shift == .on { shift = .off }
            }
            .buttonStyle(KeyButtonStyle())
        }
    }

    private func display(_ key: String) -> String {
        guard page == .letters else { return key }
        return shift == .off ? key : key.uppercased()
    }
}

private struct KeyButtonStyle: ButtonStyle {
    var wide: Bool = false
    var emphasized: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 42)
            .padding(.horizontal, wide ? 8 : 0)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(emphasized ? Color(uiColor: .tertiarySystemFill) : Color(uiColor: .secondarySystemBackground))
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
