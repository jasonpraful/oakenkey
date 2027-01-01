import SwiftUI

/// Lets another key finish a space that is still under the thumb. Fast typists
/// press the next letter before lifting off the space bar.
@MainActor
final class OakKeyRollover {
    fileprivate var commit: (() -> Void)?
    func commitPendingTap() { commit?() }
}

/// The one wooden key. Tap for a space, hold to talk, slide up to keep talking.
struct OakKey: View {
    enum Mode {
        /// Dictation is unavailable, so this is an ordinary space bar.
        case spaceOnly
        case ready
        /// Dictating while the finger stays down.
        case held
        /// Dictating hands-free. A tap stops it.
        case handsFree
        /// The final transcript is being written. Touches wait.
        case finishing
    }

    let mode: Mode
    let level: CGFloat
    let haptics: OakHaptics
    let rollover: OakKeyRollover
    let onSpace: () -> Void
    let onTalk: () -> Void
    let onLetGo: () -> Void
    let onKeepListening: () -> Void
    let onStop: () -> Void

    private enum Touch { case up, down, talking, spent }

    static let height: CGFloat = 62
    private static let holdDelay: Duration = .milliseconds(300)
    private static let slideToKeep: CGFloat = -40
    private static let travel: CGFloat = 3

    @State private var touch: Touch = .up
    @State private var holdTask: Task<Void, Never>?
    @GestureState private var isTouching = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        ZStack(alignment: .top) {
            shape.fill(Color(uiColor: OakPalette.edge))
            face
                .frame(height: Self.height - 4)
                .background(Color(uiColor: OakPalette.face))
                .clipShape(shape)
                .offset(y: isDown ? Self.travel : 0)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .clipShape(shape)
        .contentShape(Rectangle())
        .animation(.easeOut(duration: isDown ? 0.03 : 0.12), value: isDown)
        .gesture(press)
        .onChange(of: isTouching) { _, touching in
            guard !touching else { return }
            // onEnded runs for a normal release. If the system took the touch
            // away instead, nothing else will put the key back up.
            Task { @MainActor in
                if !isTouching, touch != .up { cancelTouch() }
            }
        }
        .onAppear { haptics.prepare() }
        .onDisappear { cancelTouch() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("oakKey")
        .accessibilityAction { mode == .handsFree || mode == .held ? onStop() : tapSpace() }
    }

    private var isDown: Bool { touch == .down || touch == .talking }

    private var face: some View {
        ZStack(alignment: .leading) {
            OakGrain(swell: swell)
                .stroke(Color(uiColor: OakPalette.grain), lineWidth: 1.2)
                .mask(LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.14), location: 0),
                        .init(color: .black.opacity(0.14), location: isDictating ? 0.42 : 0.62),
                        .init(color: .black, location: isDictating ? 0.6 : 0.84),
                    ],
                    startPoint: .leading, endPoint: .trailing
                ))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: swell)

            HStack(spacing: 10) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 19, weight: .semibold))
                        .frame(width: 22)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 17, weight: .semibold))
                    if mode == .ready {
                        Text("tap for space").font(.system(size: 12.5, weight: .medium))
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color(uiColor: OakPalette.ink))
            .padding(.horizontal, 14)
        }
    }

    private var isDictating: Bool { mode == .held || mode == .handsFree }

    private var swell: CGFloat {
        switch mode {
        case .held, .handsFree: return reduceMotion ? 0.7 : 0.35 + level * 0.9
        case .finishing: return 0.1
        case .ready, .spaceOnly: return 0.45
        }
    }

    private var title: String {
        switch mode {
        case .spaceOnly: return "space"
        case .ready: return "Hold to talk"
        case .held: return "Let go to finish"
        case .handsFree: return "Tap to stop"
        case .finishing: return "Finishing"
        }
    }

    private var symbol: String? {
        switch mode {
        case .spaceOnly, .finishing: return nil
        case .ready, .held: return "mic.fill"
        case .handsFree: return "stop.fill"
        }
    }

    private var accessibilityLabel: String {
        switch mode {
        case .spaceOnly, .ready: return "Space"
        case .held, .handsFree: return "Stop dictation"
        case .finishing: return "Finishing dictation"
        }
    }

    // MARK: - Touch

    private var press: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isTouching) { _, touching, _ in touching = true }
            .onChanged { value in
                if touch == .up { begin() }
                if touch == .talking, value.translation.height < Self.slideToKeep {
                    touch = .spent
                    haptics.play(.latch)
                    onKeepListening()
                }
            }
            .onEnded { _ in end() }
    }

    private func begin() {
        guard mode != .finishing else {
            touch = .spent
            return
        }
        touch = .down
        haptics.play(.press)
        if mode == .ready || mode == .spaceOnly {
            rollover.commit = {
                guard touch == .down else { return }
                holdTask?.cancel()
                touch = .spent
                rollover.commit = nil
                onSpace()
            }
        }
        guard mode == .ready else { return }
        holdTask = Task { @MainActor in
            try? await Task.sleep(for: Self.holdDelay)
            guard !Task.isCancelled, touch == .down else { return }
            touch = .talking
            rollover.commit = nil
            // Before the mic opens, so the knock is not in the recording.
            haptics.play(.engage)
            onTalk()
        }
    }

    private func end() {
        let finished = touch
        reset()
        switch finished {
        case .down:
            if mode == .handsFree {
                haptics.play(.settle)
                onStop()
            } else {
                haptics.play(.release)
                onSpace()
            }
        case .talking:
            haptics.play(.settle)
            onLetGo()
        case .up, .spent:
            break
        }
    }

    private func cancelTouch() {
        let wasTalking = touch == .talking
        reset()
        if wasTalking { onLetGo() }
    }

    private func reset() {
        holdTask?.cancel()
        holdTask = nil
        rollover.commit = nil
        touch = .up
    }

    private func tapSpace() {
        guard mode != .finishing else { return }
        haptics.play(.press)
        onSpace()
    }
}

/// Grain lines running along the key and around one knot. `swell` opens and
/// closes them, which makes the wood itself the level meter.
private struct OakGrain: Shape {
    var swell: CGFloat

    var animatableData: CGFloat {
        get { swell }
        set { swell = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let mid = rect.midY
        let knot = rect.width * 0.72
        let scale = rect.height / 100 * swell * 1.5
        for line in -5...5 where line != 0 {
            let n = CGFloat(line)
            let side: CGFloat = line > 0 ? 1 : -1
            var points: [CGPoint] = []
            var x: CGFloat = 0
            while x <= rect.width + 8 {
                let around = exp(-pow((x - knot) / 44, 2))
                let drift = exp(-pow((x - rect.width * 0.25) / 70, 2)) * 4 * sin(n * 1.7 + x / 30)
                let y = n * 9 + side * around * (20 - abs(n) * 2.5) + drift
                points.append(CGPoint(x: x, y: mid + y * scale))
                x += 8
            }
            path.addLines(points)
        }
        for radius in [CGSize(width: 17, height: 12), CGSize(width: 8, height: 5)] {
            path.addEllipse(in: CGRect(
                x: knot - radius.width, y: mid - radius.height * scale,
                width: radius.width * 2, height: radius.height * 2 * scale
            ))
        }
        return path
    }
}

enum OakPalette {
    static let face = UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.796, green: 0.588, blue: 0.322, alpha: 1)
        : UIColor(red: 0.835, green: 0.639, blue: 0.380, alpha: 1) }
    static let edge = UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.490, green: 0.322, blue: 0.125, alpha: 1)
        : UIColor(red: 0.604, green: 0.416, blue: 0.180, alpha: 1) }
    static let grain = UIColor(red: 0.435, green: 0.271, blue: 0.078, alpha: 0.6)
    static let ink = UIColor(red: 0.165, green: 0.098, blue: 0.012, alpha: 1)
}
