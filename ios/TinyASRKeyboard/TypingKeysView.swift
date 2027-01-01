import SwiftUI

enum KeyPage {
    case letters, numbers, symbols, emoji
}

enum KeyboardMetrics {
    static let keyHeight: CGFloat = 46
    static let rowGap: CGFloat = 9
    static let keyGap: CGFloat = 6
    /// Three rows of keys. Emoji, history and live words use the same space.
    static let contentHeight = keyHeight * 3 + rowGap * 2
}

/// The three character rows. The bottom row belongs to the keyboard, because
/// the oak key stays put while this area changes.
struct TypingKeysView: View {
    @Binding var page: KeyPage
    let onInsertText: (String) -> Void
    let onBackspace: () -> Void

    @State private var shift: ShiftState = .off

    private enum ShiftState {
        case off, on, locked
    }

    var body: some View {
        VStack(spacing: KeyboardMetrics.rowGap) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(spacing: KeyboardMetrics.keyGap) {
                    ForEach(row, id: \.self) { key in
                        keyButton(key)
                    }
                }
                .padding(.horizontal, page == .letters && index == 1 ? 19 : 0)
            }
        }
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
        case .emoji:
            return []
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
                Image(systemName: shift == .locked ? "capslock.fill" : shift == .on ? "shift.fill" : "shift")
            }
            .buttonStyle(KeyButtonStyle(kind: .function, width: 46))
            .accessibilityLabel(shift == .locked ? "Caps lock on" : shift == .on ? "Shift on" : "Shift")
        case "delete":
            Button(action: onBackspace) {
                Image(systemName: "delete.left")
            }
            .buttonStyle(KeyButtonStyle(kind: .function, width: 46))
            .accessibilityLabel("Delete")
        case "#+=":
            Button("#+=") { page = .symbols }
                .buttonStyle(KeyButtonStyle(kind: .function, width: 46))
        case "123":
            Button("123") { page = .numbers }
                .buttonStyle(KeyButtonStyle(kind: .function, width: 46))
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

struct KeyButtonStyle: ButtonStyle {
    enum Kind { case character, function }

    var kind: Kind = .character
    var width: CGFloat?
    var height = KeyboardMetrics.keyHeight

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: kind == .character ? 22 : 16, weight: kind == .character ? .regular : .medium))
            .foregroundStyle(Color(uiColor: KeyboardChrome.ink))
            .lineLimit(1)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .frame(width: width, height: height)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color(uiColor: kind == .function ? KeyboardChrome.keyFillEmphasized : KeyboardChrome.keyFill))
                    .shadow(color: Color(uiColor: KeyboardChrome.keyShadow), radius: 0, y: 1)
            )
            .opacity(configuration.isPressed ? 0.65 : 1)
            // Half the gap belongs to each neighbour, so a near miss still types.
            .contentShape(Rectangle().inset(by: -3))
    }
}

enum KeyboardChrome {
    static let fill = dynamic(light: (0.812, 0.839, 0.827), dark: (0.106, 0.129, 0.122))
    static let keyFill = dynamic(light: (0.984, 0.988, 0.984), dark: (0.239, 0.275, 0.263))
    static let keyFillEmphasized = dynamic(light: (0.702, 0.741, 0.725), dark: (0.169, 0.200, 0.188))
    static let keyShadow = dynamic(light: (0.490, 0.537, 0.522), dark: (0.043, 0.055, 0.051))
    static let ink = dynamic(light: (0.090, 0.125, 0.114), dark: (0.945, 0.961, 0.953))
    static let inkSecondary = dynamic(light: (0.290, 0.349, 0.325), dark: (0.667, 0.718, 0.698))

    private static func dynamic(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> UIColor {
        UIColor { trait in
            let c = trait.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        }
    }
}
