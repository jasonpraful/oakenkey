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
    /// False for the moment between asking for the microphone and getting it.
    let isMicOpen: Bool
    let level: CGFloat
    let haptics: OakHaptics
    let rollover: OakKeyRollover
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
    @GestureState private var isTouching = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        OakBlock(depth: depth, tilt: reduceMotion ? 0 : tilt) {
            face
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .gesture(press)
        .onChange(of: isTouching) { _, touching in
            guard !touching else { return }
            // onEnded runs for a normal release. If the system took the touch
            // away instead, nothing else will put the key back up.
            Task { @MainActor in
                if !isTouching, touch != .up { cancelTouch() }
            }
        }
        .onChange(of: mode == .handsFree, initial: true) { _, locked in
            withAnimation(motion(Self.springBack)) { isLatched = locked }
        }
        .onAppear { haptics.prepare() }
        .onDisappear { cancelTouch() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("oakKey")
        .accessibilityAction { mode == .handsFree || mode == .held ? onStop() : tapSpace() }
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

    private var press: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isTouching) { _, touching, _ in touching = true }
            .onChanged { value in
                if touch == .up { begin(at: value.startLocation.x) }
                if touch == .talking, value.translation.height < Self.slideToKeep {
                    touch = .spent
                    rise()
                    haptics.play(.latch)
                    onKeepListening()
                }
            }
            .onEnded { _ in end() }
    }

    private func begin(at x: CGFloat) {
        guard mode != .finishing else {
            touch = .spent
            return
        }
        touch = .down
        sink(at: x)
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
            withAnimation(motion(.spring(duration: 0.22, bounce: 0.3))) {
                finger = .leaning
                tilt = 0
            }
            rollover.commit = nil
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
        rollover.commit = nil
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
    /// plays as the key moves, not before.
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
        if let beat { haptics.play(beat) }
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
        haptics.play(.press)
        onSpace()
    }
}
