import XCTest
@testable import Oakenkey

@MainActor
final class KeyTouchEngineTests: XCTestCase {
    private let width: CGFloat = 378 // iPhone 390pt minus 12pt outer padding

    private func makeEngine(page: KeyPage = .letters, swipes: Bool = true) -> (KeyTouchEngine, KeyHitGrid) {
        let grid = KeyHitGrid(page: page, width: width)
        let engine = KeyTouchEngine(grid: grid)
        engine.swipesEnabled = swipes
        return (engine, grid)
    }

    // MARK: - Spatial Hit Grid (Zero Dead Zones)

    func testGridHasZeroDeadZonesAcrossAllRowsGapsAndMargins() {
        let grid = KeyHitGrid(page: .letters, width: width)
        // Sample every 2pt across the entire keyboard area including outer edges
        // and vertical row gaps.
        for x in stride(from: -5.0, through: Double(width) + 5.0, by: 2.0) {
            for y in stride(from: -3.0, through: Double(KeyboardMetrics.contentHeight) + 3.0, by: 2.0) {
                XCTAssertNotNil(grid.key(at: CGPoint(x: x, y: y)), "Dead zone at (\(x), \(y))")
            }
        }
    }

    func testMiddleRowSideMarginsMapToAAndL() {
        let grid = KeyHitGrid(page: .letters, width: width)
        let row1Y = KeyboardMetrics.keyHeight + KeyboardMetrics.rowGap + KeyboardMetrics.keyHeight / 2
        // Inside the 19pt inset left of 'a' and right of 'l'
        XCTAssertEqual(grid.key(at: CGPoint(x: 4, y: row1Y))?.id, "a")
        XCTAssertEqual(grid.key(at: CGPoint(x: width - 4, y: row1Y))?.id, "l")
    }

    func testVerticalRowGapsResolveToNearestKey() {
        let grid = KeyHitGrid(page: .letters, width: width)
        let w = grid.key(named: "w")!
        let s = grid.key(named: "s")!
        // Just below 'w' -> 'w'
        XCTAssertEqual(grid.key(at: CGPoint(x: w.center.x, y: w.frame.maxY + 2), applyParallax: false)?.id, "w")
        // Just above 's' -> 's'
        XCTAssertEqual(grid.key(at: CGPoint(x: s.center.x, y: s.frame.minY - 2), applyParallax: false)?.id, "s")
    }

    // MARK: - Dynamic Contextual Hit Targets (Real Fast-Typing Slips)

    func testDynamicHitTargetsCorrectBorderSlipsFromRealTyping() {
        let grid = KeyHitGrid(page: .letters, width: width)
        let h = grid.key(named: "h")!
        let j = grid.key(named: "j")!
        let t = grid.key(named: "t")!
        let g = grid.key(named: "g")!
        let o = grid.key(named: "o")!
        let k = grid.key(named: "k")!
        let u = grid.key(named: "u")!
        let i = grid.key(named: "i")!

        // After 't', tapping the left edge of 'j' snaps to 'h' ("th" not "tj").
        let leftEdgeOfJ = CGPoint(x: j.frame.minX + 4, y: j.center.y)
        XCTAssertEqual(grid.key(at: leftEdgeOfJ, biasPrefix: "t")?.id, "h")

        // Dead-center tap on 'j' stays 'j' even after 't' (core lock).
        XCTAssertEqual(grid.key(at: CGPoint(x: j.center.x, y: j.center.y + KeyHitGrid.thumbParallaxY), biasPrefix: "t")?.id, "j")

        // Without dynamic bias (e.g. password/URL field), left edge of 'j' stays 'j'.
        XCTAssertEqual(grid.key(at: leftEdgeOfJ, biasPrefix: nil)?.id, "j")

        // After "wha", tapping the top edge of 'g' snaps to 't' ("what" not "whag").
        let topEdgeOfG = CGPoint(x: g.center.x, y: g.frame.minY + 4)
        XCTAssertEqual(grid.key(at: topEdgeOfG, biasPrefix: "wha")?.id, "t")

        // After "y", tapping the top edge of 'k' snaps to 'o' ("you" not "yku").
        let topEdgeOfK = CGPoint(x: k.center.x, y: k.frame.minY + 4)
        XCTAssertEqual(grid.key(at: topEdgeOfK, biasPrefix: "y")?.id, "o")

        // After "abo", tapping the top edge of 'j' snaps to 'u' ("about" not "abotj").
        let topEdgeOfJ = CGPoint(x: j.center.x, y: j.frame.minY + 4)
        XCTAssertEqual(grid.key(at: topEdgeOfJ, biasPrefix: "abo")?.id, "u")

        // After "hist", tapping the right edge of 'i' snaps to 'o' ("history" not "histiey").
        let rightEdgeOfI = CGPoint(x: i.frame.maxX - 3, y: i.center.y)
        XCTAssertEqual(grid.key(at: rightEdgeOfI, biasPrefix: "hist")?.id, "o")
        _ = (h, t, o, u)
    }

    func testRolloverUpdatesPrefixBeforeResolvingSecondThumb() {
        let (engine, grid) = makeEngine(swipes: true)
        var typed = ""
        engine.usesDynamicHitTargets = { true }
        engine.prefixProvider = { typed.lowercased() }
        engine.onEvent = { event in
            if case .insertKey(let text) = event { typed += text }
        }

        let t = grid.key(named: "t")!.center
        let j = grid.key(named: "j")!
        let leftEdgeOfJ = CGPoint(x: j.frame.minX + 4, y: j.center.y)

        // Thumb 1 lands on 't', thumb 2 lands on the left edge of 'j' BEFORE thumb 1 lifts.
        // Rollover commits 't' first so prefix is "t", biasing thumb 2 cleanly to 'h'!
        engine.touchBegan(id: 1, at: t, time: 0.00)
        engine.touchBegan(id: 2, at: leftEdgeOfJ, time: 0.04)
        engine.touchEnded(id: 2, at: leftEdgeOfJ, time: 0.07)
        engine.touchEnded(id: 1, at: t, time: 0.08)

        XCTAssertEqual(typed, "th")
    }

    func testCentersMatchTypingKeysViewCenters() {
        let grid = KeyHitGrid(page: .letters, width: 390)
        let centers = TypingKeysView.centers(width: 390)
        XCTAssertEqual(centers.count, 26)
        for (letter, center) in centers {
            let key = grid.key(named: String(letter))
            XCTAssertNotNil(key)
            XCTAssertEqual(key!.center.x, center.x, accuracy: 0.001)
            XCTAssertEqual(key!.center.y, center.y, accuracy: 0.001)
        }
    }

    // MARK: - Multi-Touch Rollover & Order Preservation

    func testOverlappingTwoThumbTypingPreservesTouchDownOrder() {
        let (engine, grid) = makeEngine(swipes: true)
        var typed = ""
        var ticks = 0
        engine.onEvent = { event in
            switch event {
            case .touchDown: ticks += 1
            case .insertKey(let text): typed += text
            default: break
            }
        }

        // Simulate fast two-thumb typing "weird":
        // 'w' down -> 'e' down BEFORE 'w' lifts -> 'e' lifts FIRST -> 'w' lifts SECOND!
        let w = grid.key(named: "w")!.center
        let e = grid.key(named: "e")!.center
        let i = grid.key(named: "i")!.center
        let r = grid.key(named: "r")!.center
        let d = grid.key(named: "d")!.center

        engine.touchBegan(id: 1, at: w, time: 0.00)
        engine.touchBegan(id: 2, at: e, time: 0.04) // commits 'w' immediately
        engine.touchEnded(id: 2, at: e, time: 0.07) // lifts BEFORE 'w' -> commits 'e'
        engine.touchEnded(id: 1, at: w, time: 0.08) // already committed -> no duplicate

        engine.touchBegan(id: 3, at: i, time: 0.10)
        engine.touchBegan(id: 4, at: r, time: 0.13) // commits 'i'
        engine.touchBegan(id: 5, at: d, time: 0.16) // commits 'r'
        engine.touchEnded(id: 3, at: i, time: 0.17)
        engine.touchEnded(id: 4, at: r, time: 0.18)
        engine.touchEnded(id: 5, at: d, time: 0.20) // commits 'd'

        XCTAssertEqual(typed, "weird")
        XCTAssertEqual(ticks, 5)
    }

    func testFastTapDriftDoesNotDropOrHijackIntoSwipe() {
        let (engine, grid) = makeEngine(swipes: true)
        var typed = ""
        var swiped = false
        engine.onEvent = { event in
            switch event {
            case .insertKey(let text): typed += text
            case .swipeEnded: swiped = true
            default: break
            }
        }

        // Thumb lands on 's' and rolls 24pt upward toward 'w' in 60ms (the old
        // DragGesture(minimumDistance: 18) hijacked this!).
        let s = grid.key(named: "s")!.center
        engine.touchBegan(id: 1, at: s, time: 0.00)
        engine.touchMoved(id: 1, to: CGPoint(x: s.x, y: s.y - 24), time: 0.04)
        engine.touchEnded(id: 1, at: CGPoint(x: s.x, y: s.y - 24), time: 0.06)

        XCTAssertEqual(typed, "s")
        XCTAssertFalse(swiped)
    }

    func testFastTapDriftWithoutSwipeStaysAnchoredToLandingKey() {
        let (engine, grid) = makeEngine(swipes: false)
        var typed = ""
        engine.onEvent = { event in
            if case .insertKey(let text) = event { typed += text }
        }

        // Fast 70ms tap lands on 's', drifts onto 'w' before lifting -> stays 's'.
        let s = grid.key(named: "s")!.center
        let w = grid.key(named: "w")!.center
        engine.touchBegan(id: 1, at: s, time: 0.00)
        engine.touchMoved(id: 1, to: w, time: 0.05)
        engine.touchEnded(id: 1, at: w, time: 0.07)

        XCTAssertEqual(typed, "s")
    }

    func testDeliberateSlowSlideReselectsKeyWhenSwipeIsOff() {
        let (engine, grid) = makeEngine(swipes: false)
        var typed = ""
        engine.onEvent = { event in
            if case .insertKey(let text) = event { typed += text }
        }

        // User touches 's', pauses/slides deliberately to 'd' after 200ms, lifts -> 'd'.
        let s = grid.key(named: "s")!.center
        let d = grid.key(named: "d")!.center
        engine.touchBegan(id: 1, at: s, time: 0.00)
        engine.touchMoved(id: 1, to: d, time: 0.20)
        engine.touchEnded(id: 1, at: d, time: 0.25)

        XCTAssertEqual(typed, "d")
    }

    // MARK: - Swiping

    func testDeliberateSingleFingerSwipeEmitsSwipeEnded() {
        let (engine, grid) = makeEngine(swipes: true)
        var swipePoints: [CGPoint] = []
        var typed = ""
        engine.onEvent = { event in
            switch event {
            case .insertKey(let text): typed += text
            case .swipeEnded(let points, _): swipePoints = points
            default: break
            }
        }

        let h = grid.key(named: "h")!.center
        let e = grid.key(named: "e")!.center
        let l = grid.key(named: "l")!.center
        let o = grid.key(named: "o")!.center

        engine.touchBegan(id: 1, at: h, time: 0.00)
        engine.touchMoved(id: 1, to: e, time: 0.08)
        engine.touchMoved(id: 1, to: l, time: 0.16)
        engine.touchMoved(id: 1, to: o, time: 0.24)
        engine.touchEnded(id: 1, at: o, time: 0.26)

        XCTAssertEqual(typed, "")
        XCTAssertGreaterThanOrEqual(swipePoints.count, 4)
    }

    func testShortAccidentalSwipeProvidesStartKeyFallback() {
        let (engine, grid) = makeEngine(swipes: true)
        var fallback: String?
        engine.onEvent = { event in
            if case .swipeEnded(_, let key) = event { fallback = key }
        }

        // Fast 90ms flick of 38pt across a neighbouring key -> if decoder finds
        // no word, engine supplies the start key so the press is never dropped.
        let s = grid.key(named: "s")!.center
        let d = grid.key(named: "d")!.center
        engine.touchBegan(id: 1, at: s, time: 0.00)
        engine.touchMoved(id: 1, to: d, time: 0.06)
        engine.touchEnded(id: 1, at: d, time: 0.09)

        XCTAssertEqual(fallback, "s")
    }

    // MARK: - Shift Chording & Caps Lock

    func testShiftChordingCapitalizesHeldLettersThenTurnsOff() {
        let (engine, grid) = makeEngine(swipes: true)
        var typed = ""
        engine.onEvent = { event in
            if case .insertKey(let text) = event { typed += text }
        }

        let shift = grid.key(named: "shift")!.center
        let u = grid.key(named: "u")!.center
        let s = grid.key(named: "s")!.center
        let a = grid.key(named: "a")!.center

        engine.touchBegan(id: 1, at: shift, time: 0.00)
        XCTAssertEqual(engine.shift, .on)

        engine.touchBegan(id: 2, at: u, time: 0.04)
        engine.touchEnded(id: 2, at: u, time: 0.07)
        engine.touchBegan(id: 3, at: s, time: 0.10)
        engine.touchEnded(id: 3, at: s, time: 0.13)
        engine.touchBegan(id: 4, at: a, time: 0.16)
        engine.touchEnded(id: 4, at: a, time: 0.19)

        engine.touchEnded(id: 1, at: shift, time: 0.22)
        XCTAssertEqual(engine.shift, .off)

        // Next letter after releasing shift is lowercase.
        engine.touchBegan(id: 5, at: a, time: 0.26)
        engine.touchEnded(id: 5, at: a, time: 0.29)

        XCTAssertEqual(typed, "USAa")
    }

    func testShiftDoubleTapLocksAndLetterResetsDoubleTapWindow() {
        let (engine, grid) = makeEngine(swipes: false)
        var typed = ""
        engine.onEvent = { event in
            if case .insertKey(let text) = event { typed += text }
        }
        let shift = grid.key(named: "shift")!.center
        let a = grid.key(named: "a")!.center

        // Tap shift, type 'a', tap shift again within 0.35s -> should NOT lock caps!
        engine.touchBegan(id: 1, at: shift, time: 1.00)
        engine.touchEnded(id: 1, at: shift, time: 1.03)
        engine.touchBegan(id: 2, at: a, time: 1.10)
        engine.touchEnded(id: 2, at: a, time: 1.13)
        engine.touchBegan(id: 3, at: shift, time: 1.20)
        engine.touchEnded(id: 3, at: shift, time: 1.23)
        XCTAssertEqual(engine.shift, .on, "typing between shift taps must not lock caps")
        XCTAssertEqual(typed, "A")

        // Double tap shift directly -> locks caps.
        engine.touchBegan(id: 4, at: shift, time: 1.35)
        engine.touchEnded(id: 4, at: shift, time: 1.38)
        XCTAssertEqual(engine.shift, .locked)

        // Single tap unlocks.
        engine.touchBegan(id: 5, at: shift, time: 2.00)
        engine.touchEnded(id: 5, at: shift, time: 2.03)
        XCTAssertEqual(engine.shift, .off)
    }

    // MARK: - Cross-Surface Rollover (Letter <-> Space)

    func testBidirectionalRolloverBetweenLettersAndSpacebar() {
        let (engine, grid) = makeEngine(swipes: true)
        let rollover = KeyboardRollover()
        let gridOwner = NSObject()
        let spaceOwner = NSObject()

        var output = ""
        var spacePending = false

        rollover.register(owner: gridOwner) { engine.commitPendingTaps() }
        rollover.register(owner: spaceOwner) {
            guard spacePending else { return }
            spacePending = false
            output += " "
        }

        engine.onEvent = { event in
            switch event {
            case .touchDown:
                rollover.willPressKey(from: gridOwner)
            case .insertKey(let text):
                output += text
            default:
                break
            }
        }

        let a = grid.key(named: "a")!.center
        let b = grid.key(named: "b")!.center

        // 1. Touch down on 'a' (still held!)
        engine.touchBegan(id: 1, at: a, time: 0.00)
        // 2. Thumb touches down on Space BEFORE 'a' lifts -> commits 'a' first!
        rollover.willPressKey(from: spaceOwner)
        spacePending = true
        // 3. Touch down on 'b' BEFORE Space lifts -> commits ' ' before 'b'!
        engine.touchBegan(id: 2, at: b, time: 0.05)
        // 4. Fingers lift in arbitrary order
        engine.touchEnded(id: 1, at: a, time: 0.07)
        if spacePending { spacePending = false; output += " " }
        engine.touchEnded(id: 2, at: b, time: 0.09)

        XCTAssertEqual(output, "a b")
    }

    // MARK: - Delete Rollover

    func testDeleteStopsImmediatelyWhenNextKeyTouchesDown() {
        let (engine, grid) = makeEngine(swipes: false)
        var events: [KeyTouchEngine.Event] = []
        engine.onEvent = { events.append($0) }

        let del = grid.key(named: "delete")!.center
        let a = grid.key(named: "a")!.center

        engine.touchBegan(id: 1, at: del, time: 0.00)
        engine.touchBegan(id: 2, at: a, time: 0.05)
        engine.touchEnded(id: 2, at: a, time: 0.08)
        engine.touchEnded(id: 1, at: del, time: 0.10)

        XCTAssertEqual(events.filter { $0 == .deleteStart }.count, 1)
        XCTAssertEqual(events.filter { $0 == .deleteStop }.count, 1)
        XCTAssertEqual(events.filter { $0 == .insertKey("a") }.count, 1)
    }
}
