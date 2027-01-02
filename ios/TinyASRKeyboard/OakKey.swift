import SwiftUI
import UIKit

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
    /// False for the moment between asking for the microphone and getting it.
    let isMicOpen: Bool
    let level: CGFloat
    let haptics: OakHaptics
    let rollover: KeyboardRollover
    let onSpace: () -> Void
    let onTalk: () -> Void
    let onLetGo: () -> Void
    let onKeepListening: () -> Void
    let onStop: () -> Void

    private enum Touch { case up, down, talking, spent }

    static let height = OakBlockMetrics.height
    private static let holdDelay: Duration = .milliseconds(300)
    private static let slideToKeep: CGFloat = -40
    /// A quick tap can lift before the screen has drawn the press. The space is
    /// typed at once, but the key stays down long enough to be seen.
    private static let shortestPress: Duration = .milliseconds(85)

    private static let springBack = Animation.spring(duration: 0.26, bounce: 0.42)

    /// What the wood is doing, which can trail the touch by a few frames.
    private enum Finger { case lifted, resting, leaning }

    @State private var touch: Touch = .up
    @State private var finger: Finger = .lifted
    @State private var isLatched = false
    @State private var shownSwell: CGFloat = 0.45
    @State private var tilt: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var pressedAt = ContinuousClock.now
    @State private var liftTask: Task<Void, Never>?
    @State private var holdTask: Task<Void, Never>?
    @State private var suppressReleaseHaptic = false
    @State private var rolloverToken = NSObject()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        OakBlock(depth: depth, tilt: reduceMotion ? 0 : tilt) {
            face
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .overlay {
            OakTouchArea(
                accessibilityLabel: accessibilityLabel,
                onBegan: { x in
                    rollover.willPressKey(from: rolloverToken)
                    begin(at: x)
                },
                onMoved: { dy in
                    if touch == .talking, dy < Self.slideToKeep {
                        touch = .spent
                        rise()
                        haptics.play(.latch)
                        onKeepListening()
                    }
                },
                onEnded: { end() },
                onCancelled: { cancelTouch() },
                onAccessibilityActivate: {
                    if mode == .handsFree || mode == .held { onStop() } else { tapSpace() }
                }
            )
        }
        .onChange(of: mode == .handsFree, initial: true) { _, locked in
            withAnimation(motion(Self.springBack)) { isLatched = locked }
        }
        .onAppear {
            haptics.prepare()
            rollover.register(owner: rolloverToken) {
                handleOtherKeyPressed()
            }
        }
        .onDisappear {
            rollover.unregister(owner: rolloverToken)
            cancelTouch()
        }
    }

    /// How far the key has sunk. Every state has its own height, so the key
    /// shows what it is doing even before the label is read.
    private var depth: CGFloat {
        switch finger {
        case .resting: return OakBlockMetrics.pressed
        case .leaning: return OakBlockMetrics.seated
        case .lifted: return isLatched ? OakBlockMetrics.latched : 0
        }
    }

    private var face: some View {
        ZStack(alignment: .leading) {
            OakGrainLines(swell: shownSwell, clearing: isDictating ? 0.42 : 0.62)
                // Animated on its own. Tied to the key's change of width, the
                // grain would trail behind and show a cut edge inside the key.
                .onChange(of: swell, initial: true) { _, new in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { shownSwell = new }
                }

            HStack(spacing: 8) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 20)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 15.5, weight: .semibold))
                    if mode == .ready {
                        Text("tap for space").font(.system(size: 11.5, weight: .medium))
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color(uiColor: OakPalette.ink))
            // Light catches the lower lip of each letter, as if burned in.
            .shadow(color: .white.opacity(0.28), radius: 0, y: 0.7)
            .padding(.horizontal, 14)
        }
    }

    private var isDictating: Bool { mode == .held || mode == .handsFree }

    private var swell: CGFloat {
        switch mode {
        case .held, .handsFree: return reduceMotion ? 0.7 : 0.35 + level * 0.9
        case .finishing: return 0.3
        case .ready, .spaceOnly: return 0.45
        }
    }

    private var title: String {
        switch mode {
        case .spaceOnly: return "space"
        case .ready: return "Hold to talk"
        case .held: return isMicOpen ? "Let go to finish" : "Getting ready"
        case .handsFree: return isMicOpen ? "Tap to stop" : "Getting ready"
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

    private func handleOtherKeyPressed() {
        // Another key landed while space was either held or springing back:
        // suppress any delayed release click so haptics never clash.
        suppressReleaseHaptic = true
        guard touch == .down, mode == .ready || mode == .spaceOnly else { return }
        holdTask?.cancel()
        holdTask = nil
        touch = .spent
        onSpace()
    }

    private func begin(at x: CGFloat) {
        guard mode != .finishing else {
            touch = .spent
            return
        }
        touch = .down
        suppressReleaseHaptic = false
        sink(at: x)
        haptics.play(.press)
        guard mode == .ready else { return }
        holdTask = Task { @MainActor in
            try? await Task.sleep(for: Self.holdDelay)
            guard !Task.isCancelled, touch == .down else { return }
            touch = .talking
            withAnimation(motion(.spring(duration: 0.22, bounce: 0.3))) {
                finger = .leaning
                tilt = 0
            }
            // Before the mic opens, so the knock is not in the recording.
            haptics.play(.engage)
            onTalk()
        }
    }

    private func end() {
        let finished = touch
        reset()
        if finished != .down || mode == .handsFree { rise() }
        switch finished {
        case .down:
            if mode == .handsFree {
                haptics.play(.settle)
                onStop()
            } else {
                rise(with: .release)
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
        rise()
        if wasTalking { onLetGo() }
    }

    private func reset() {
        holdTask?.cancel()
        holdTask = nil
        touch = .up
    }

    // MARK: - Movement

    /// Down fast and dead, because wood stops hard when it bottoms out. The end
    /// under the finger goes down first.
    private func sink(at x: CGFloat) {
        liftTask?.cancel()
        liftTask = nil
        pressedAt = .now
        withAnimation(.easeOut(duration: 0.045)) {
            finger = .resting
            tilt = width > 0 ? min(max(x / width * 2 - 1, -1), 1) : 0
        }
    }

    /// Up slower than down, a hair past level, then still. The release knock
    /// plays as the key moves, not before, unless the user already moved on to
    /// the next key.
    private func rise(with beat: OakHaptics.Beat? = nil) {
        guard finger != .lifted else { return }
        liftTask?.cancel()
        let wait = Self.shortestPress - pressedAt.duration(to: .now)
        guard wait > .zero else {
            lift(with: beat)
            return
        }
        liftTask = Task { @MainActor in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            lift(with: beat)
        }
    }

    private func lift(with beat: OakHaptics.Beat?) {
        liftTask = nil
        if let beat, !(beat == .release && suppressReleaseHaptic) {
            haptics.play(beat)
        }
        withAnimation(motion(Self.springBack)) {
            finger = .lifted
            tilt = 0
        }
    }

    private func motion(_ spring: Animation) -> Animation {
        reduceMotion ? .easeOut(duration: 0.08) : spring
    }

    private func tapSpace() {
        guard mode != .finishing else { return }
        rollover.willPressKey(from: rolloverToken)
        haptics.play(.press)
        onSpace()
    }
}

/// Real UIKit multi-touch capture for the space bar so overlapping thumb taps
/// with the letter grid never cancel each other or lose spaces.
private struct OakTouchArea: UIViewRepresentable {
    let accessibilityLabel: String
    let onBegan: (CGFloat) -> Void
    let onMoved: (CGFloat) -> Void
    let onEnded: () -> Void
    let onCancelled: () -> Void
    let onAccessibilityActivate: () -> Void

    func makeUIView(context: Context) -> OakTouchView {
        let view = OakTouchView()
        apply(to: view)
        return view
    }

    func updateUIView(_ view: OakTouchView, context: Context) {
        apply(to: view)
    }

    private func apply(to view: OakTouchView) {
        view.accessibilityLabel = accessibilityLabel
        view.onBegan = onBegan
        view.onMoved = onMoved
        view.onEnded = onEnded
        view.onCancelled = onCancelled
        view.onAccessibilityActivate = onAccessibilityActivate
    }
}

private final class OakTouchView: UIView {
    var onBegan: (CGFloat) -> Void = { _ in }
    var onMoved: (CGFloat) -> Void = { _ in }
    var onEnded: () -> Void = {}
    var onCancelled: () -> Void = {}
    var onAccessibilityActivate: () -> Void = {}

    private var activeTouch: UITouch?
    private var startY: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isMultipleTouchEnabled = true
        isExclusiveTouch = false
        isAccessibilityElement = true
        accessibilityTraits = [.button, .keyboardKey]
        accessibilityIdentifier = "oakKey"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityActivate() -> Bool {
        onAccessibilityActivate()
        return true
    }

    /// Claim the lower half of the 9pt gap above the space bar and half the
    /// horizontal gap beside adjacent keys so there are no dead strips.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.inset(by: UIEdgeInsets(top: -5.5, left: -3, bottom: -6, right: -3)).contains(point)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard activeTouch == nil, let touch = touches.first else { return }
        activeTouch = touch
        let point = touch.location(in: self)
        startY = point.y
        onBegan(point.x)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let activeTouch, touches.contains(activeTouch) else { return }
        onMoved(activeTouch.location(in: self).y - startY)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let activeTouch, touches.contains(activeTouch) else { return }
        self.activeTouch = nil
        onEnded()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let activeTouch, touches.contains(activeTouch) else { return }
        self.activeTouch = nil
        onCancelled()
    }
}
