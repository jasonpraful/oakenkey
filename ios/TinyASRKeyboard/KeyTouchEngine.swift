import CoreGraphics
import Foundation

/// Coordinates pending-tap rollover across separate key surfaces (the letter
/// grid, the oak space bar, and the bottom-row action keys) so overlapping
/// touches always commit in touch-down order and never collide on haptics.
@MainActor
final class KeyboardRollover {
    private var handlers: [ObjectIdentifier: () -> Void] = [:]

    func register(owner: AnyObject, commitPending: @escaping () -> Void) {
        handlers[ObjectIdentifier(owner)] = commitPending
    }

    func unregister(owner: AnyObject) {
        handlers.removeValue(forKey: ObjectIdentifier(owner))
    }

    /// Call on touch-down of any key surface. Commits pending taps on every
    /// other surface in press order and suppresses late release haptics.
    func willPressKey(from source: AnyObject? = nil) {
        let excluded = source.map(ObjectIdentifier.init)
        for (id, commit) in handlers where id != excluded {
            commit()
        }
    }
}

/// Exact key geometry and zero-dead-zone Voronoi hit testing for the three
/// character rows. Matches the SwiftUI layout pixel-for-pixel.
struct KeyHitGrid: Equatable {
    struct Key: Equatable {
        let id: String
        let row: Int
        let column: Int
        let frame: CGRect
        let isLetter: Bool
        let isFunction: Bool

        var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
    }

    static let middleInset: CGFloat = 19
    static let sideKeyWidth: CGFloat = 46
    /// Capacitive thumb strikes approach from below, landing ~3.5pt lower than
    /// the visual target. Shifting hit-testing up by this amount restores Row 0
    /// accuracy without affecting dead-center taps on any row.
    static let thumbParallaxY: CGFloat = 3.5

    let page: KeyPage
    let width: CGFloat
    let keys: [Key]
    let rows: [[Key]]
    let keyPitch: CGFloat

    init(page: KeyPage, width: CGFloat) {
        self.page = page
        self.width = width
        let gap = KeyboardMetrics.keyGap
        self.keyPitch = width > 0 ? (width + gap) / 10 : 0

        let rowLabels = Self.rowLabels(for: page)
        guard width > 0, !rowLabels.isEmpty else {
            self.keys = []
            self.rows = []
            return
        }

        let keyHeight = KeyboardMetrics.keyHeight
        let rowGap = KeyboardMetrics.rowGap
        var allKeys: [Key] = []
        var grouped: [[Key]] = []

        for (rowIndex, labels) in rowLabels.enumerated() {
            let y = (keyHeight + rowGap) * CGFloat(rowIndex)
            var rowKeys: [Key] = []

            if rowIndex == 2, labels.count >= 3 {
                let side = Self.sideKeyWidth
                let middleCount = labels.count - 2
                let middleWidth = max(1, (width - side * 2 - gap * CGFloat(labels.count - 1)) / CGFloat(middleCount))

                for (col, label) in labels.enumerated() {
                    let frame: CGRect
                    if col == 0 {
                        frame = CGRect(x: 0, y: y, width: side, height: keyHeight)
                    } else if col == labels.count - 1 {
                        frame = CGRect(x: width - side, y: y, width: side, height: keyHeight)
                    } else {
                        let x = side + gap + (middleWidth + gap) * CGFloat(col - 1)
                        frame = CGRect(x: x, y: y, width: middleWidth, height: keyHeight)
                    }
                    let key = Key(
                        id: label,
                        row: rowIndex,
                        column: col,
                        frame: frame,
                        isLetter: page == .letters && label.count == 1 && label.first?.isLetter == true,
                        isFunction: Self.isFunctionKey(label)
                    )
                    rowKeys.append(key)
                    allKeys.append(key)
                }
            } else {
                let inset: CGFloat = (page == .letters && rowIndex == 1) ? Self.middleInset : 0
                let keyWidth = max(1, (width - inset * 2 - gap * CGFloat(labels.count - 1)) / CGFloat(labels.count))
                for (col, label) in labels.enumerated() {
                    let x = inset + (keyWidth + gap) * CGFloat(col)
                    let frame = CGRect(x: x, y: y, width: keyWidth, height: keyHeight)
                    let key = Key(
                        id: label,
                        row: rowIndex,
                        column: col,
                        frame: frame,
                        isLetter: page == .letters && label.count == 1 && label.first?.isLetter == true,
                        isFunction: Self.isFunctionKey(label)
                    )
                    rowKeys.append(key)
                    allKeys.append(key)
                }
            }
            grouped.append(rowKeys)
        }

        self.keys = allKeys
        self.rows = grouped
    }

    static func rowLabels(for page: KeyPage) -> [[String]] {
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

    private static func isFunctionKey(_ label: String) -> Bool {
        label == "shift" || label == "delete" || label == "#+=" || label == "123"
    }

    /// Maps any point in or beside the grid to the nearest key with zero dead
    /// zones: inside a keycap always wins; gaps and outer margins snap cleanly
    /// to the closest key edge.
    ///
    /// When `biasPrefix` is provided (letter page with autocorrect enabled),
    /// touches in the border zone of a key expand slightly toward high-probability
    /// next letters from `TypingLanguageModel`, while dead-center core taps stay
    /// locked to their geometric key.
    func key(at rawPoint: CGPoint, biasPrefix: String? = nil, applyParallax: Bool = true) -> Key? {
        guard !keys.isEmpty else { return nil }
        let point = applyParallax ? CGPoint(x: rawPoint.x, y: rawPoint.y - Self.thumbParallaxY) : rawPoint
        guard let geometric = pureGeometricKey(at: point) else { return nil }

        guard let biasPrefix,
              page == .letters,
              geometric.isLetter,
              keyPitch > 0 else {
            return geometric
        }

        // Core lock: intentional dead-center taps always produce the exact key.
        let coreHalfW = geometric.frame.width * 0.22
        let coreHalfH = geometric.frame.height * 0.22
        if abs(point.x - geometric.center.x) <= coreHalfW,
           abs(point.y - geometric.center.y) <= coreHalfH {
            return geometric
        }

        let (probs, hasStrongMatch) = TypingLanguageModel.shared.nextLetterProbabilities(after: biasPrefix)
        guard !probs.isEmpty else { return geometric }

        let rowPitch = KeyboardMetrics.keyHeight + KeyboardMetrics.rowGap
        var bestKey = geometric
        var bestScore = Double.infinity

        for candidate in keys where candidate.isLetter {
            let nx = Double((point.x - candidate.center.x) / keyPitch)
            let ny = Double((point.y - candidate.center.y) / rowPitch)
            let normalizedDist = hypot(nx, ny)
            guard normalizedDist <= 1.25, let ch = candidate.id.first else { continue }
            let prob = probs[ch] ?? 0
            let bonus = prob > 0 ? 0.34 * pow(prob, 0.40) : 0
            let penalty = (hasStrongMatch && prob < 0.002) ? 0.22 : 0
            let score = normalizedDist - bonus + penalty
            if score < bestScore {
                bestScore = score
                bestKey = candidate
            }
        }
        return bestKey
    }

    private func pureGeometricKey(at point: CGPoint) -> Key? {
        if let direct = keys.first(where: { $0.frame.contains(point) }) {
            return direct
        }
        return keys.min { Self.distanceSquared(from: point, to: $0.frame) < Self.distanceSquared(from: point, to: $1.frame) }
    }

    func key(named id: String) -> Key? {
        keys.first { $0.id == id }
    }

    /// Centers of letter keys for swipe decoding.
    var letterCenters: [Character: CGPoint] {
        var result: [Character: CGPoint] = [:]
        for key in keys where key.isLetter {
            if let ch = key.id.first {
                result[ch] = key.center
            }
        }
        return result
    }

    private static func distanceSquared(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx: CGFloat
        if point.x < rect.minX {
            dx = rect.minX - point.x
        } else if point.x > rect.maxX {
            dx = point.x - rect.maxX
        } else {
            dx = 0
        }
        let dy: CGFloat
        if point.y < rect.minY {
            dy = rect.minY - point.y
        } else if point.y > rect.maxY {
            dy = point.y - rect.maxY
        } else {
            dy = 0
        }
        return dx * dx + dy * dy
    }
}

/// Multi-touch state machine for the three typing rows.
///
/// Design goals for fast thumb typing:
/// - Tracks every simultaneous finger independently (no single-touch drops).
/// - Rollover: touching a second key immediately commits the first finger's
///   pending key in exact touch-down order, preventing transpositions ("ht").
/// - Touch-down anchoring: fast taps commit the accurate landing key instead of
///   cancelling or drifting onto a neighbour as the thumb lifts.
/// - Swipe-typing only engages on a single finger after moving clearly into
///   another key (~0.85 key pitches), never hijacking fast two-thumb taps.
/// - Shift supports both tap/double-tap caps lock and hold-shift chording.
@MainActor
final class KeyTouchEngine {
    enum ShiftState: Equatable {
        case off, on, locked
    }

    enum Event: Equatable {
        case touchDown(key: String)
        case insertKey(String)
        case deleteStart
        case deleteStop
        case pageChange(KeyPage)
        case shiftChanged(ShiftState)
        case swipeEnded(points: [CGPoint], fallbackKey: String?)
    }

    private enum TouchPhase {
        case pendingTap
        case committed
        case swiping
        case deleteHold
        case shiftTap(turnedOnFromOff: Bool)
        case shiftChord
    }

    private struct ActiveTouch {
        let id: Int
        let sequence: Int
        let startPoint: CGPoint
        var currentPoint: CGPoint
        let startedAt: TimeInterval
        let startKey: KeyHitGrid.Key
        var activeKey: KeyHitGrid.Key
        var phase: TouchPhase
        var trail: [CGPoint]
        var maxDisplacement: CGFloat = 0
    }

    static let doubleTapInterval: TimeInterval = 0.35
    /// Deliberate slow-slide reselection threshold (when swipe is off).
    static let reselectDelay: TimeInterval = 0.14
    /// Dragging far above the keyboard cancels an uncommitted tap.
    static let cancelAboveY: CGFloat = -64

    var grid: KeyHitGrid
    var swipesEnabled: Bool = false
    var capitalizesEverything: Bool = false
    /// When returning true, border taps on the letter grid bias gently toward
    /// likely next letters for the current word prefix.
    var usesDynamicHitTargets: () -> Bool = { false }
    var prefixProvider: () -> String = { "" }
    private(set) var shift: ShiftState = .off
    private(set) var highlightedFrames: [CGRect] = []
    private(set) var swipeTrail: [CGPoint] = []

    var onEvent: (Event) -> Void = { _ in }
    var onVisualChange: () -> Void = {}

    private var touches: [Int: ActiveTouch] = [:]
    private var nextSequence = 0
    private var shiftTappedAt: TimeInterval = -.infinity

    init(grid: KeyHitGrid = KeyHitGrid(page: .letters, width: 0)) {
        self.grid = grid
    }

    var hasPendingTouches: Bool {
        touches.values.contains {
            if case .pendingTap = $0.phase { return true }
            return false
        }
    }

    var isShiftHeld: Bool {
        touches.values.contains {
            switch $0.phase {
            case .shiftTap, .shiftChord: return true
            default: return false
            }
        }
    }

    var isShiftChordActive: Bool {
        touches.values.contains {
            if case .shiftChord = $0.phase { return true }
            return false
        }
    }

    func setExternalCapital(_ wantsCapital: Bool, notify: Bool = true) {
        guard shift != .locked, !isShiftHeld else { return }
        let target: ShiftState = wantsCapital ? .on : .off
        if shift != target {
            shift = target
            if notify { onEvent(.shiftChanged(shift)) }
        }
    }

    func updateLayout(page: KeyPage, width: CGFloat) {
        let pageChanged = grid.page != page
        guard pageChanged || abs(grid.width - width) > 0.5 else { return }
        grid = KeyHitGrid(page: page, width: width)
        if pageChanged {
            cancelAllTouches()
        } else {
            refreshVisuals()
        }
    }

    /// Commits all uncommitted taps in touch-down order. Called when another
    /// surface (such as the space bar or return key) receives a touch-down.
    func commitPendingTaps() {
        let pending = touches.values
            .filter {
                switch $0.phase {
                case .pendingTap, .deleteHold: return true
                default: return false
                }
            }
            .sorted { $0.sequence < $1.sequence }

        guard !pending.isEmpty else { return }
        for item in pending {
            guard var current = touches[item.id] else { continue }
            switch current.phase {
            case .pendingTap:
                current.phase = .committed
                touches[item.id] = current
                emitKey(current.activeKey.id)
            case .deleteHold:
                current.phase = .committed
                touches[item.id] = current
                onEvent(.deleteStop)
            default:
                break
            }
        }
        refreshVisuals()
    }

    func cancelAllTouches() {
        let hadDelete = touches.values.contains {
            if case .deleteHold = $0.phase { return true }
            return false
        }
        let hadShiftChord = isShiftChordActive
        touches.removeAll()
        if hadDelete { onEvent(.deleteStop) }
        if hadShiftChord, shift != .locked {
            setShift(.off)
        }
        refreshVisuals()
    }

    // MARK: - Touch Lifecycle

    func touchBegan(id: Int, at point: CGPoint, time: TimeInterval) {
        guard grid.key(at: point) != nil else { return }

        // First commit any earlier pending taps in touch-down order so the
        // prefix is already updated before resolving this touch's dynamic target.
        let earlier = touches.values.sorted { $0.sequence < $1.sequence }
        let rawKey = grid.key(at: point)!

        // Notify immediately for haptic tick + cross-surface rollover (e.g. space bar).
        onEvent(.touchDown(key: rawKey.id))

        for item in earlier {
            guard var existing = touches[item.id] else { continue }
            switch existing.phase {
            case .pendingTap:
                existing.phase = .committed
                touches[item.id] = existing
                emitKey(existing.activeKey.id)
            case .deleteHold:
                existing.phase = .committed
                touches[item.id] = existing
                onEvent(.deleteStop)
            case .shiftTap:
                // User held shift and tapped another key: chord it.
                if rawKey.id != "shift" {
                    existing.phase = .shiftChord
                    touches[item.id] = existing
                    shiftTappedAt = -.infinity
                }
            case .swiping:
                // A second finger landed during an accidental tiny swipe -> commit
                // the start key as a tap instead of losing it.
                if existing.maxDisplacement < grid.keyPitch * 1.35, time - existing.startedAt < 0.16 {
                    existing.phase = .committed
                    existing.trail = []
                    touches[item.id] = existing
                    emitKey(existing.startKey.id)
                } else {
                    let points = existing.trail
                    existing.phase = .committed
                    existing.trail = []
                    touches[item.id] = existing
                    onEvent(.swipeEnded(points: points, fallbackKey: nil))
                }
            case .committed, .shiftChord:
                break
            }
        }

        let biasPrefix = (usesDynamicHitTargets() && grid.page == .letters) ? prefixProvider() : nil
        guard let key = grid.key(at: point, biasPrefix: biasPrefix) else { return }

        let sequence = nextSequence
        nextSequence += 1

        let phase: TouchPhase
        switch key.id {
        case "delete":
            phase = .deleteHold
            onEvent(.deleteStart)
        case "shift":
            let turnedOnFromOff = (shift == .off)
            if turnedOnFromOff {
                setShift(.on)
            }
            phase = .shiftTap(turnedOnFromOff: turnedOnFromOff)
        default:
            phase = .pendingTap
        }

        let trackTrail = swipesEnabled && grid.page == .letters && key.isLetter
        touches[id] = ActiveTouch(
            id: id,
            sequence: sequence,
            startPoint: point,
            currentPoint: point,
            startedAt: time,
            startKey: key,
            activeKey: key,
            phase: phase,
            trail: trackTrail ? [point] : []
        )
        refreshVisuals()
    }

    func touchMoved(id: Int, to point: CGPoint, time: TimeInterval) {
        guard var touch = touches[id] else { return }
        touch.currentPoint = point
        let displacement = hypot(point.x - touch.startPoint.x, point.y - touch.startPoint.y)
        if displacement > touch.maxDisplacement {
            touch.maxDisplacement = displacement
        }

        switch touch.phase {
        case .committed, .shiftTap, .shiftChord:
            touches[id] = touch
            return

        case .deleteHold:
            // Sliding far away from Delete stops auto-repeat safely.
            if displacement > max(56, grid.keyPitch * 1.6) {
                touch.phase = .committed
                touches[id] = touch
                onEvent(.deleteStop)
                refreshVisuals()
            } else {
                touches[id] = touch
            }
            return

        case .swiping:
            if let last = touch.trail.last, hypot(point.x - last.x, point.y - last.y) >= 2 {
                touch.trail.append(point)
            }
            touches[id] = touch
            refreshVisuals()
            return

        case .pendingTap:
            if swipesEnabled && grid.page == .letters && touch.startKey.isLetter {
                if let last = touch.trail.last, hypot(point.x - last.x, point.y - last.y) >= 2 {
                    touch.trail.append(point)
                }
                let activeUncommitted = touches.values.filter {
                    switch $0.phase {
                    case .pendingTap, .swiping: return true
                    default: return false
                    }
                }.count
                let swipeThreshold: CGFloat = (time - touch.startedAt >= 0.05)
                    ? max(26, grid.keyPitch * 0.72)
                    : max(30, grid.keyPitch * 0.85)
                if activeUncommitted == 1,
                   displacement >= swipeThreshold,
                   let underFinger = grid.key(at: point),
                   underFinger.id != touch.startKey.id {
                    touch.phase = .swiping
                    touches[id] = touch
                    refreshVisuals()
                    return
                }
                touches[id] = touch
                return
            }

            // Without swipe typing: lock fast taps (< 140ms) to their landing key
            // so thumb roll-off never picks a neighbour. Slow deliberate slides
            // re-select the key under the finger.
            let reselectThreshold = max(18, grid.keyPitch * 0.55)
            if time - touch.startedAt >= Self.reselectDelay,
               displacement >= reselectThreshold,
               let hovered = grid.key(at: point),
               !hovered.isFunction,
               hovered.id != touch.activeKey.id {
                touch.activeKey = hovered
                touches[id] = touch
                refreshVisuals()
            } else {
                touches[id] = touch
            }
        }
    }

    func touchEnded(id: Int, at point: CGPoint, time: TimeInterval) {
        guard var touch = touches.removeValue(forKey: id) else { return }
        touch.currentPoint = point

        switch touch.phase {
        case .pendingTap:
            if point.y >= Self.cancelAboveY {
                emitKey(touch.activeKey.id)
            }

        case .swiping:
            if touch.trail.last != point {
                touch.trail.append(point)
            }
            let isShortFlick = touch.maxDisplacement < grid.keyPitch * 1.45 && (time - touch.startedAt) < 0.24
            let fallback = isShortFlick ? touch.startKey.id : nil
            onEvent(.swipeEnded(points: touch.trail, fallbackKey: fallback))

        case .deleteHold:
            onEvent(.deleteStop)

        case .shiftTap(let turnedOnFromOff):
            let isDoubleTap = (time - shiftTappedAt) < Self.doubleTapInterval
            shiftTappedAt = isDoubleTap ? -.infinity : time
            if isDoubleTap, shift != .locked {
                setShift(.locked)
            } else if turnedOnFromOff {
                // Already switched .off -> .on on touch-down.
                setShift(.on)
            } else {
                // Was .on or .locked -> turn off.
                setShift(.off)
            }

        case .shiftChord:
            if shift != .locked {
                setShift(.off)
            }

        case .committed:
            break
        }

        refreshVisuals()
    }

    func touchCancelled(id: Int) {
        guard let touch = touches.removeValue(forKey: id) else { return }
        switch touch.phase {
        case .deleteHold:
            onEvent(.deleteStop)
        case .shiftTap(let turnedOnFromOff):
            if turnedOnFromOff, shift == .on { setShift(.off) }
        case .shiftChord:
            if shift != .locked { setShift(.off) }
        default:
            break
        }
        refreshVisuals()
    }

    // MARK: - Helpers

    func display(_ key: String) -> String {
        guard grid.page == .letters else { return key }
        return shift == .off ? key : key.uppercased()
    }

    private func emitKey(_ key: String) {
        shiftTappedAt = -.infinity
        switch key {
        case "#+=":
            onEvent(.pageChange(.symbols))
        case "123":
            onEvent(.pageChange(.numbers))
        case "shift", "delete":
            break
        default:
            onEvent(.insertKey(display(key)))
            if shift == .on, !capitalizesEverything, !isShiftChordActive {
                setShift(.off)
            }
        }
    }

    private func setShift(_ newState: ShiftState) {
        guard shift != newState else { return }
        shift = newState
        onEvent(.shiftChanged(newState))
    }

    private func refreshVisuals() {
        var frames: [CGRect] = []
        var trail: [CGPoint] = []
        for touch in touches.values {
            switch touch.phase {
            case .pendingTap, .deleteHold, .shiftTap, .shiftChord:
                frames.append(touch.activeKey.frame)
            case .swiping:
                trail = touch.trail
            case .committed:
                break
            }
        }
        highlightedFrames = frames
        swipeTrail = trail
        onVisualChange()
    }
}
