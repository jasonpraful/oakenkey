import CoreHaptics
import UIKit

/// The feel of a wooden key: a dull knock, then a short hum through the block.
///
/// Core Haptics gives the hum. Where it is unavailable, such as an extension
/// that is refused an engine, UIKit impacts stand in for it.
@MainActor
final class OakHaptics {
    enum Beat {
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

    private var engine: CHHapticEngine?
    private var engineRunning = false
    private let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private let rigid = UIImpactFeedbackGenerator(style: .rigid)

    /// Call when the key appears, so the first press is not late.
    func prepare() {
        heavy.prepare()
        rigid.prepare()
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        if engine == nil {
            engine = try? CHHapticEngine()
            engine?.playsHapticsOnly = true
            engine?.stoppedHandler = { [weak self] _ in
                Task { @MainActor in self?.engineRunning = false }
            }
            engine?.resetHandler = { [weak self] in
                Task { @MainActor in
                    self?.engineRunning = false
                    self?.prepare()
                }
            }
        }
        guard !engineRunning else { return }
        engine?.start { [weak self] error in
            Task { @MainActor in self?.engineRunning = error == nil }
        }
    }

    func stop() {
        engine?.stop()
        engineRunning = false
    }

    func play(_ beat: Beat) {
        if engineRunning, let engine,
           let pattern = try? CHHapticPattern(events: Self.knocks(beat).flatMap(Self.events), parameters: []),
           let player = try? engine.makePlayer(with: pattern),
           (try? player.start(atTime: CHHapticTimeImmediate)) != nil {
            return
        }
        playImpact(beat)
        prepare()
    }

    private static func knocks(_ beat: Beat) -> [Knock] {
        // No two knocks on wood are identical. A small drift stops fast typing
        // from feeling like a motor.
        let drift = Float.random(in: 0.94...1.06)
        switch beat {
        case .press: return [Knock(strength: 0.72 * drift, sharpness: 0.34 * drift, hum: 0.045)]
        case .release: return [Knock(strength: 0.34 * drift, sharpness: 0.52 * drift)]
        case .engage: return [Knock(strength: 0.95, sharpness: 0.18, hum: 0.11)]
        case .latch: return [Knock(strength: 0.5, sharpness: 0.6), Knock(at: 0.06, strength: 0.85, sharpness: 0.38, hum: 0.05)]
        case .settle: return [Knock(strength: 0.6, sharpness: 0.24, hum: 0.07)]
        }
    }

    private static func events(_ knock: Knock) -> [CHHapticEvent] {
        var events = [CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: knock.strength),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: knock.sharpness),
            ],
            relativeTime: knock.at
        )]
        if knock.hum > 0 {
            events.append(CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: knock.strength * 0.42),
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

    private func playImpact(_ beat: Beat) {
        switch beat {
        case .press: heavy.impactOccurred(intensity: 0.7)
        case .release: rigid.impactOccurred(intensity: 0.35)
        case .engage: heavy.impactOccurred(intensity: 1)
        case .latch:
            rigid.impactOccurred(intensity: 0.6)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [heavy] in heavy.impactOccurred(intensity: 0.85) }
        case .settle: heavy.impactOccurred(intensity: 0.55)
        }
    }
}
