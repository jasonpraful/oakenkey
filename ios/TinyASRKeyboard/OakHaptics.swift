import CoreHaptics
import SwiftUI
import UIKit

enum HapticStrength: String, CaseIterable, Identifiable {
    case off, light, medium, strong

    var id: Self { self }
    var name: String { rawValue.capitalized }

    fileprivate var scale: Float {
        switch self {
        case .off: return 0
        case .light: return 0.55
        case .medium: return 1
        case .strong: return 1.4
        }
    }
}

/// The feel of a wooden key: a dull knock, then a short hum through the block.
///
/// Core Haptics gives the hum. Where it is unavailable, such as an extension
/// that is refused an engine, UIKit impacts stand in for it.
final class OakHaptics {
    enum Beat {
        /// Any key but the oak one: a short, dry tick.
        case key
        /// Finger lands and the key bottoms out.
        case press
        /// The key springs back.
        case release
        /// Held long enough: the key seats deeper and the mic opens.
        case engage
        /// Slid up: two quick clicks, like a wooden latch.
        case latch
        /// Dictation ends and the key settles.
        case settle
    }

    private struct Knock {
        var at: TimeInterval = 0
        var strength: Float
        /// Low is dull and woody, high is glassy.
        var sharpness: Float
        /// Length of the hum after the knock. Zero leaves it dry.
        var hum: TimeInterval = 0
    }

    /// Creating and starting an engine can take a while, and the keys must not
    /// wait for it. Everything that touches the engine runs here.
    private let queue = DispatchQueue(label: "com.jasonpraful.oakenkey.haptics", qos: .userInteractive)
    private var engine: CHHapticEngine?
    private var engineRunning = false
    @MainActor private lazy var heavy = UIImpactFeedbackGenerator(style: .heavy)
    @MainActor private lazy var rigid = UIImpactFeedbackGenerator(style: .rigid)

    /// Call when the key appears, so the first press is not late.
    @MainActor func prepare() {
        let store = ModelStore.shared
        guard store.keyHaptics != .off || store.spaceHaptics != .off else { return }
        queue.async { self.startEngine() }
    }

    func stop() {
        queue.async {
            self.engine?.stop()
            self.engineRunning = false
        }
    }

    @MainActor func play(_ beat: Beat) {
        let strength = beat == .key ? ModelStore.shared.keyHaptics : ModelStore.shared.spaceHaptics
        guard strength != .off else { return }
        let scale = strength.scale
        queue.async {
            if self.engineRunning, let engine = self.engine,
               let pattern = try? CHHapticPattern(events: Self.knocks(beat).flatMap { Self.events($0, scale: scale) }, parameters: []),
               let player = try? engine.makePlayer(with: pattern),
               (try? player.start(atTime: CHHapticTimeImmediate)) != nil {
                return
            }
            Task { @MainActor in self.playImpact(beat, scale: CGFloat(scale)) }
            self.startEngine()
        }
    }

    private func startEngine() {
        guard !engineRunning, CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        if engine == nil {
            engine = try? CHHapticEngine()
            engine?.playsHapticsOnly = true
            engine?.stoppedHandler = { [weak self] _ in
                self?.queue.async { self?.engineRunning = false }
            }
            engine?.resetHandler = { [weak self] in
                self?.queue.async {
                    self?.engineRunning = false
                    self?.startEngine()
                }
            }
        }
        engineRunning = (try? engine?.start()) != nil
    }

    private static func knocks(_ beat: Beat) -> [Knock] {
        // No two knocks on wood are identical. A small drift stops fast typing
        // from feeling like a motor.
        let drift = Float.random(in: 0.94...1.06)
        switch beat {
        case .key: return [Knock(strength: 0.5 * drift, sharpness: 0.5 * drift)]
        case .press: return [Knock(strength: 0.72 * drift, sharpness: 0.34 * drift, hum: 0.045)]
        case .release: return [Knock(strength: 0.34 * drift, sharpness: 0.52 * drift)]
        case .engage: return [Knock(strength: 0.95, sharpness: 0.18, hum: 0.11)]
        case .latch: return [Knock(strength: 0.5, sharpness: 0.6), Knock(at: 0.06, strength: 0.85, sharpness: 0.38, hum: 0.05)]
        case .settle: return [Knock(strength: 0.6, sharpness: 0.24, hum: 0.07)]
        }
    }

    private static func events(_ knock: Knock, scale: Float) -> [CHHapticEvent] {
        let strength = min(1, knock.strength * scale)
        var events = [CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: strength),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: knock.sharpness),
            ],
            relativeTime: knock.at
        )]
        if knock.hum > 0 {
            events.append(CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: strength * 0.42),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.06),
                    CHHapticEventParameter(parameterID: .decayTime, value: Float(knock.hum)),
                    CHHapticEventParameter(parameterID: .sustained, value: 0),
                ],
                relativeTime: knock.at + 0.008,
                duration: knock.hum
            ))
        }
        return events
    }

    @MainActor private func playImpact(_ beat: Beat, scale: CGFloat) {
        func hit(_ generator: UIImpactFeedbackGenerator, _ intensity: CGFloat) {
            generator.impactOccurred(intensity: min(1, intensity * scale))
        }
        switch beat {
        case .key: hit(rigid, 0.45)
        case .press: hit(heavy, 0.7)
        case .release: hit(rigid, 0.35)
        case .engage: hit(heavy, 1)
        case .latch:
            hit(rigid, 0.6)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [heavy] in hit(heavy, 0.85) }
        case .settle: hit(heavy, 0.55)
        }
    }
}

extension EnvironmentValues {
    /// Plays the tick for a key that was just pressed.
    @Entry var keyTick: @MainActor () -> Void = {}
}
