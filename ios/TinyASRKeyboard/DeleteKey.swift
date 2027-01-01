import SwiftUI

enum DeletionUnit {
    case character, word

    /// How many characters to remove before the cursor.
    func count(before text: String) -> Int {
        guard self == .word else { return 1 }
        let spaces = text.reversed().prefix { $0.isWhitespace }.count
        let word = text.dropLast(spaces).reversed().prefix { !$0.isWhitespace }.count
        return max(1, spaces + word)
    }
}

/// Deletes as the finger lands. Held down it repeats, then takes whole words,
/// like the system keyboard.
struct DeleteKey: View {
    var height = KeyboardMetrics.keyHeight
    let onDelete: (DeletionUnit) -> Void

    private static let firstRepeat: Duration = .milliseconds(450)
    private static let characterRepeat: Duration = .milliseconds(90)
    private static let wordRepeat: Duration = .milliseconds(220)
    private static let charactersBeforeWords = 20

    /// Goes back to false even when the system takes the touch away.
    @GestureState private var isPressed = false
    @State private var repeating: Task<Void, Never>?

    var body: some View {
        Image(systemName: "delete.left")
            .modifier(KeyFace(kind: .function, width: 46, height: height, isPressed: isPressed))
            .gesture(DragGesture(minimumDistance: 0).updating($isPressed) { _, pressed, _ in pressed = true })
            .onChange(of: isPressed) { _, pressed in
                if pressed { start() } else { stop() }
            }
            .onDisappear(perform: stop)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Delete")
            .accessibilityAddTraits([.isButton, .isKeyboardKey])
            .accessibilityAction { onDelete(.character) }
    }

    private func start() {
        repeating?.cancel()
        onDelete(.character)
        repeating = Task { @MainActor in
            try? await Task.sleep(for: Self.firstRepeat)
            var deleted = 0
            while !Task.isCancelled {
                let unit: DeletionUnit = deleted < Self.charactersBeforeWords ? .character : .word
                onDelete(unit)
                deleted += 1
                try? await Task.sleep(for: unit == .character ? Self.characterRepeat : Self.wordRepeat)
            }
        }
    }

    private func stop() {
        repeating?.cancel()
        repeating = nil
    }
}
