import SwiftUI

enum KeyPage {
    case letters, numbers, symbols, emoji
}

enum KeyboardMetrics {
    static let keyHeight: CGFloat = 50
    static let rowGap: CGFloat = 9
    static let keyGap: CGFloat = 6
    /// Three rows of keys. Emoji, history and live words use the same space.
    static let contentHeight = keyHeight * 3 + rowGap * 2
}

/// The three character rows. The bottom row belongs to the keyboard, because
/// the oak key stays put while this area changes.
struct TypingKeysView: View {
    @Binding var page: KeyPage
    @ObservedObject var assistant: TypingAssistant
    let onInsertText: (String) -> Void
    let onDelete: (DeletionUnit) -> Void

    @State private var shift: ShiftState = .off
    @State private var shiftTappedAt = Date.distantPast
    private static let doubleTap: TimeInterval = 0.35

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
        .onChange(of: assistant.wantsCapital, initial: true) { _, capital in
            if shift != .locked { shift = capital ? .on : .off }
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
                // Twice in a row locks, even when the first tap turned a capital off.
                let isDoubleTap = Date().timeIntervalSince(shiftTappedAt) < Self.doubleTap
                shiftTappedAt = isDoubleTap ? .distantPast : Date()
                if isDoubleTap, shift != .locked {
                    shift = .locked
                } else {
                    shift = shift == .off ? .on : .off
                }
            } label: {
                Image(systemName: shift == .locked ? "capslock.fill" : shift == .on ? "shift.fill" : "shift")
            }
            .buttonStyle(KeyButtonStyle(kind: .function, width: 46))
            .accessibilityLabel(shift == .locked ? "Caps lock on" : shift == .on ? "Shift on" : "Shift")
        case "delete":
            DeleteKey(onDelete: onDelete)
        case "#+=":
            Button("#+=") { page = .symbols }
                .buttonStyle(KeyButtonStyle(kind: .function, width: 46))
        case "123":
            Button("123") { page = .numbers }
                .buttonStyle(KeyButtonStyle(kind: .function, width: 46))
        default:
            Button(display(key)) {
                onInsertText(display(key))
                if shift == .on, !assistant.capitalizesEverything { shift = .off }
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
            .modifier(KeyFace(kind: kind, width: width, height: height, isPressed: configuration.isPressed))
    }
}

/// How a key looks, for keys that handle their own touches as well.
struct KeyFace: ViewModifier {
    let kind: KeyButtonStyle.Kind
    let width: CGFloat?
    let height: CGFloat
    let isPressed: Bool

    @Environment(\.keyTick) private var keyTick

    func body(content: Content) -> some View {
        content
            .font(.system(size: kind == .character ? 22 : 16, weight: kind == .character ? .regular : .medium))
            .foregroundStyle(Color(uiColor: KeyboardChrome.ink))
            .lineLimit(1)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .frame(width: width, height: height)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color(uiColor: kind == .function ? KeyboardChrome.keyFillEmphasized : KeyboardChrome.keyFill))
                    .shadow(color: kind == .function ? .clear : Color(uiColor: KeyboardChrome.keyShadow), radius: 0, y: 1)
            )
            .opacity(isPressed ? 0.65 : 1)
            // Half the gap belongs to each neighbour, so a near miss still types.
            .contentShape(Rectangle().inset(by: -3))
            .onChange(of: isPressed) { _, pressed in
                if pressed { keyTick() }
            }
    }
}

/// Neutral, because the panel behind is drawn by iOS and takes on some of the
/// app's colour. A tint of our own would clash with it.
enum KeyboardChrome {
    /// The iOS panel, as measured. Only the app's preview paints it. The keyboard has
    /// no background.
    static let previewPanel = dynamic(light: UIColor(red: 0.878, green: 0.882, blue: 0.910, alpha: 1), dark: UIColor(white: 0.125, alpha: 1))
    static let keyFill = dynamic(light: .white, dark: UIColor(white: 0.290, alpha: 1))
    /// See-through, so these keys always stay one step away from the panel.
    static let keyFillEmphasized = dynamic(
        light: UIColor(red: 0.220, green: 0.235, blue: 0.314, alpha: 0.17),
        dark: UIColor(white: 1, alpha: 0.085)
    )
    static let keyShadow = dynamic(light: UIColor(red: 0.220, green: 0.235, blue: 0.314, alpha: 0.34), dark: UIColor(white: 0, alpha: 0.5))
    static let ink = dynamic(light: UIColor(white: 0.067, alpha: 1), dark: UIColor(white: 0.965, alpha: 1))
    static let inkSecondary = dynamic(light: UIColor(red: 0.294, green: 0.298, blue: 0.333, alpha: 1), dark: UIColor(white: 0.720, alpha: 1))

    private static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }
}
