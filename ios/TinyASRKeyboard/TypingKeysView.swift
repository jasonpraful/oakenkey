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
    var swipes = false
    var onSwipe: ([String]) -> Void = { _ in }

    @State private var width: CGFloat = 0
    @State private var trail: [CGPoint] = []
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
                .padding(.horizontal, page == .letters && index == 1 ? Self.middleInset : 0)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .coordinateSpace(.named(Self.space))
        .task(id: swipes) { if swipes { await assistant.warmUpSwiping() } }
        .overlay { SwipeTrail(points: trail).allowsHitTesting(false) }
        .onChange(of: assistant.wantsCapital, initial: true) { _, capital in
            if shift != .locked { shift = capital ? .on : .off }
        }
    }

    // MARK: - Swiping

    private static let space = "letters"
    private static let middleInset: CGFloat = 19
    private static let sideKey: CGFloat = 46

    /// Starts on a letter and wins over its tap once the finger travels.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 18, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if trail.isEmpty { trail = [value.startLocation] }
                trail.append(value.location)
            }
            .onEnded { _ in
                let touches = trail
                trail = []
                finishSwipe(touches)
            }
    }

    private func finishSwipe(_ touches: [CGPoint]) {
        let pitch = (width + KeyboardMetrics.keyGap) / 10
        guard pitch > 0, let start = touches.first else { return }
        let centers = Self.centers(width: width).mapValues { CGPoint(x: $0.x / pitch, y: $0.y / pitch) }
        let points = touches.map { CGPoint(x: $0.x / pitch, y: $0.y / pitch) }
        // A tap that slipped a little is still a tap.
        guard points.contains(where: { hypot($0.x - points[0].x, $0.y - points[0].y) > 0.8 }) else {
            let pressed = Self.centers(width: width).min { hypot($0.value.x - start.x, $0.value.y - start.y) < hypot($1.value.x - start.x, $1.value.y - start.y) }
            if let pressed { press(String(pressed.key)) }
            return
        }
        let words = assistant.swipeWords(points, keys: centers)
        guard !words.isEmpty else { return }
        onSwipe(words.map { word in
            switch shift {
            case .off: return word
            case .on: return assistant.capitalizesEverything ? word.uppercased() : word.prefix(1).uppercased() + word.dropFirst()
            case .locked: return word.uppercased()
            }
        })
        if shift == .on, !assistant.capitalizesEverything { shift = .off }
    }

    /// Where the letters are, matching the rows laid out above.
    static func centers(width: CGFloat) -> [Character: CGPoint] {
        var centers: [Character: CGPoint] = [:]
        let gap = KeyboardMetrics.keyGap
        for (row, letters) in ["qwertyuiop", "asdfghjkl", "zxcvbnm"].enumerated() {
            let inset = [0, middleInset, sideKey + gap][row]
            let key = (width - inset * 2 - gap * CGFloat(letters.count - 1)) / CGFloat(letters.count)
            let y = (KeyboardMetrics.keyHeight + KeyboardMetrics.rowGap) * CGFloat(row) + KeyboardMetrics.keyHeight / 2
            for (column, letter) in letters.enumerated() {
                centers[letter] = CGPoint(x: inset + (key + gap) * CGFloat(column) + key / 2, y: y)
            }
        }
        return centers
    }

    private func press(_ key: String) {
        onInsertText(display(key))
        if shift == .on, !assistant.capitalizesEverything { shift = .off }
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
            .buttonStyle(KeyButtonStyle(kind: .function, width: Self.sideKey))
            .accessibilityLabel(shift == .locked ? "Caps lock on" : shift == .on ? "Shift on" : "Shift")
        case "delete":
            DeleteKey(onDelete: onDelete)
        case "#+=":
            Button("#+=") { page = .symbols }
                .buttonStyle(KeyButtonStyle(kind: .function, width: Self.sideKey))
        case "123":
            Button("123") { page = .numbers }
                .buttonStyle(KeyButtonStyle(kind: .function, width: Self.sideKey))
        default:
            Button(display(key)) { press(key) }
                .buttonStyle(KeyButtonStyle())
                .highPriorityGesture(swipe, including: swipes && page == .letters ? .all : .subviews)
        }
    }

    private func display(_ key: String) -> String {
        guard page == .letters else { return key }
        return shift == .off ? key : key.uppercased()
    }
}

/// The line under the finger. Only its recent part shows, thinning out behind.
private struct SwipeTrail: View {
    let points: [CGPoint]

    var body: some View {
        Canvas { context, _ in
            let recent = Array(points.suffix(28))
            guard recent.count > 1 else { return }
            for index in 1..<recent.count {
                let age = CGFloat(index) / CGFloat(recent.count)
                var line = Path()
                line.move(to: recent[index - 1])
                line.addLine(to: recent[index])
                context.stroke(
                    line, with: .color(Color(uiColor: OakPalette.face).opacity(0.25 + 0.6 * age)),
                    style: StrokeStyle(lineWidth: 2 + 6 * age, lineCap: .round)
                )
            }
        }
        .accessibilityHidden(true)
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
