import CoreHaptics
import QuartzCore
import SwiftUI
import UIKit
import os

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
///
/// Designed for rapid typing:
/// - Never blocks the playback queue on `CHHapticEngine.start()`.
/// - Reuses pre-built pattern players instead of allocating per keystroke.
/// - Throttles overlapping key ticks and drops stale ticks so fast bursts stay
///   crisp and never buzz late.
/// - Falls back synchronously to pre-prepared UIImpactFeedbackGenerator when
///   Core Haptics is stopped or starting.
final class OakHaptics: @unchecked Sendable {
    enum Beat: Hashable {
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

    private struct PlayerKey: Hashable {
        let beat: Beat
        let strength: HapticStrength
    }

    private static let minKeyTickInterval: CFTimeInterval = 0.022
    private static let staleKeyTickAge: CFTimeInterval = 0.035
    private static let restartBackoff: CFTimeInterval = 5.0
    private static let keyDrifts: [Float] = [0.96, 1.0, 1.04]

    /// Everything that touches `CHHapticEngine` runs on this queue.
    private let queue = DispatchQueue(label: "com.jasonpraful.oakenkey.haptics", qos: .userInteractive)
    private let readyLock = OSAllocatedUnfairLock(initialState: false)
    private var engine: CHHapticEngine?
    private var isStarting = false
    private var retryAfter: CFTimeInterval = 0
    private var players: [PlayerKey: [CHHapticPatternPlayer]] = [:]
    private var keyPoolIndex = 0

    @MainActor private var lastKeyTickAt: CFTimeInterval = 0
    @MainActor private lazy var heavy = UIImpactFeedbackGenerator(style: .heavy)
    @MainActor private lazy var rigid = UIImpactFeedbackGenerator(style: .rigid)

    private var isEngineReady: Bool {
        get { readyLock.withLock { $0 } }
        set { readyLock.withLock { $0 = newValue } }
    }

    /// Call when the keyboard appears (and after dictation ends) so the first
    /// press is never late.
    @MainActor func prepare() {
        let store = ModelStore.shared
        guard store.keyHaptics != .off || store.spaceHaptics != .off else { return }
        rigid.prepare()
        heavy.prepare()
        queue.async { [weak self] in
            self?.retryAfter = 0
            self?.startEngineAsync()
        }
    }

    func stop() {
        isEngineReady = false
        queue.async { [weak self] in
            guard let self else { return }
            self.isStarting = false
            self.players.removeAll()
            self.engine?.stop(completionHandler: nil)
        }
    }

    @MainActor func play(_ beat: Beat) {
        let strength = beat == .key ? ModelStore.shared.keyHaptics : ModelStore.shared.spaceHaptics
        guard strength != .off else { return }

        let now = CACurrentMediaTime()
        if beat == .key {
            guard now - lastKeyTickAt >= Self.minKeyTickInterval else { return }
            lastKeyTickAt = now
        }

        // Fast synchronous fallback when Core Haptics is not running (never hop
        // to the background queue and bounce back to MainActor).
        guard isEngineReady else {
            playImpact(beat, scale: CGFloat(strength.scale))
            queue.async { [weak self] in self?.startEngineAsync() }
            return
        }

        let requestedAt = now
        queue.async { [weak self] in
            guard let self else { return }
            // Never play a delayed ghost key tick after a momentary stall.
            if beat == .key, CACurrentMediaTime() - requestedAt > Self.staleKeyTickAge {
                return
            }
            if self.playWithCoreHaptics(beat, strength: strength) {
                return
            }
            self.isEngineReady = false
            self.players.removeAll()
            // Only fall back to UIKit if the tick is still fresh.
            if beat != .key || CACurrentMediaTime() - requestedAt <= Self.staleKeyTickAge {
                Task { @MainActor [weak self] in
                    self?.playImpact(beat, scale: CGFloat(strength.scale))
                }
            }
            self.startEngineAsync()
        }
    }

    // MARK: - Core Haptics (queue-confined)

    private func playWithCoreHaptics(_ beat: Beat, strength: HapticStrength) -> Bool {
        guard isEngineReady, let engine else { return false }
        let cacheKey = PlayerKey(beat: beat, strength: strength)
        let pool: [CHHapticPatternPlayer]
        if let cached = players[cacheKey], !cached.isEmpty {
            pool = cached
        } else {
            let built = buildPlayers(for: beat, strength: strength, engine: engine)
            guard !built.isEmpty else { return false }
            players[cacheKey] = built
            pool = built
        }

        let player: CHHapticPatternPlayer
        if beat == .key, pool.count > 1 {
            player = pool[keyPoolIndex % pool.count]
            keyPoolIndex = (keyPoolIndex + 1) % pool.count
        } else {
            player = pool[0]
        }

        do {
            try player.start(atTime: CHHapticTimeImmediate)
            return true
        } catch {
            return false
        }
    }

    private func buildPlayers(for beat: Beat, strength: HapticStrength, engine: CHHapticEngine) -> [CHHapticPatternPlayer] {
        let scale = strength.scale
        let drifts = beat == .key ? Self.keyDrifts : [Float(1.0)]
        var built: [CHHapticPatternPlayer] = []
        for drift in drifts {
            let events = Self.knocks(beat, drift: drift).flatMap { Self.events($0, scale: scale) }
            guard let pattern = try? CHHapticPattern(events: events, parameters: []),
                  let player = try? engine.makePlayer(with: pattern) else { continue }
            built.append(player)
        }
        return built
    }

    private func startEngineAsync() {
        guard !isEngineReady, !isStarting else { return }
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        let now = CACurrentMediaTime()
        guard now >= retryAfter else { return }

        if engine == nil {
            guard let created = try? CHHapticEngine() else {
                retryAfter = now + Self.restartBackoff
                return
            }
            created.playsHapticsOnly = true
            created.stoppedHandler = { [weak self] _ in
                guard let self else { return }
                self.isEngineReady = false
                self.queue.async {
                    self.isStarting = false
                    self.players.removeAll()
                }
            }
            created.resetHandler = { [weak self] in
                guard let self else { return }
                self.isEngineReady = false
                self.queue.async {
                    self.isStarting = false
                    self.players.removeAll()
                    self.retryAfter = 0
                    self.startEngineAsync()
                }
            }
            engine = created
        }

        guard let engine else { return }
        isStarting = true
        engine.start { [weak self] error in
            guard let self else { return }
            self.queue.async {
                self.isStarting = false
                if error == nil {
                    self.isEngineReady = true
                    self.retryAfter = 0
                } else {
                    self.isEngineReady = false
                    self.players.removeAll()
                    self.retryAfter = CACurrentMediaTime() + Self.restartBackoff
                }
            }
        }
    }

    private static func knocks(_ beat: Beat, drift: Float) -> [Knock] {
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
            generator.prepare()
        }
        switch beat {
        case .key: hit(rigid, 0.45)
        case .press: hit(heavy, 0.7)
        case .release: hit(rigid, 0.35)
        case .engage: hit(heavy, 1)
        case .latch:
            hit(rigid, 0.6)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
                guard let self else { return }
                self.heavy.impactOccurred(intensity: min(1, 0.85 * scale))
                self.heavy.prepare()
            }
        case .settle: hit(heavy, 0.55)
        }
    }
}

/// Equatable wrapper so storing key haptics in the SwiftUI environment never
/// invalidates dependent key views on parent re-renders.
struct KeyTick: Equatable {
    private weak var haptics: OakHaptics?

    init(_ haptics: OakHaptics? = nil) {
        self.haptics = haptics
    }

    @MainActor func callAsFunction() {
        haptics?.play(.key)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.haptics === rhs.haptics
    }
}

extension EnvironmentValues {
    /// Plays the tick for a key that was just pressed.
    @Entry var keyTick = KeyTick()
}
