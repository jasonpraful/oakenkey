import SwiftUI
import UIKit

/// Switches keyboards. Always on screen, so there is a way out even where iOS
/// does not draw a globe of its own.
struct GlobeKey: View {
    let width: CGFloat
    /// Connects the button to iOS: a tap switches, a hold lists the keyboards.
    /// That needs the real touch events, which SwiftUI does not pass on.
    let connect: (UIButton) -> Void

    @State private var isPressed = false

    var body: some View {
        Image(systemName: "globe")
            .font(.system(size: 19))
            .modifier(KeyFace(kind: .function, width: width, height: OakKey.height, isPressed: isPressed))
            .accessibilityHidden(true)
            .overlay { TouchArea(connect: connect, isPressed: $isPressed) }
    }

    private struct TouchArea: UIViewRepresentable {
        let connect: (UIButton) -> Void
        @Binding var isPressed: Bool

        func makeUIView(context: Context) -> UIButton {
            let button = UIButton()
            button.accessibilityLabel = "Switch keyboard"
            let pressed = $isPressed
            button.addAction(UIAction { _ in pressed.wrappedValue = true }, for: .touchDown)
            button.addAction(
                UIAction { _ in pressed.wrappedValue = false },
                for: [.touchUpInside, .touchUpOutside, .touchCancel]
            )
            connect(button)
            return button
        }

        func updateUIView(_ button: UIButton, context: Context) {}
    }
}
