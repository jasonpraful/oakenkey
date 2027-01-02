import CoreGraphics
import Foundation

/// Finds the word drawn by sliding over the letters.
///
/// Uses a SHARK2-inspired multi-channel elastic decoder:
/// - Pre-indexed `(firstLetter, lastLetter)` frequency-ranked English lexicon
///   (plus personal dictionary) so every common word is evaluated in < 2 ms
///   without hitting `UITextChecker`'s 20-completion cap.
/// - Banded Dynamic Time Warping (DTW) location channel so curved arcs, hooks,
///   and uneven finger speed never knock the trajectory out of phase.
/// - Scale- & translation-normalized shape channel so thumb offset/shrinkage
///   still matches the word's silhouette.
/// - Monotonic waypoint coverage + sharp-corner accounting so explicit turns
///   (like swinging to `p` in `"swipe"`) are respected.
/// - `UITextChecker` prefix-completion fallback for rare/non-English words.
struct SwipeDecoder {
    /// Up to twenty words that start with this, most likely first.
    let completions: (String) -> [String]
    /// Centres of the letter keys, measured in normalized key widths/rows.
    let keys: [Character: CGPoint]
    /// User's personal dictionary words, always considered alongside the lexicon.
    var ownWords: [String] = []
    /// Enable the built-in frequency-ranked English swipe lexicon.
    var usesEnglishLexicon: Bool = true

    private static let samples = 32
    private static let dtwBand = 5
    private static let maxFallbackLookups = 35
    /// Max distance from start/end of swipe to first/last letter of candidate.
    private static let endpointReach: Double = 1.55
    /// Max distance from any letter of candidate to its monotonic pass on the path.
    private static let waypointReach: Double = 1.85

    func words(for touches: [CGPoint], limit: Int = 4) -> [String] {
        let cleaned = Self.preprocess(touches)
        let path = Self.resample(cleaned, Self.samples)
        guard path.count == Self.samples, let start = path.first, let end = path.last else { return [] }

        let userLength = Self.length(path)
        let normPath = Self.normalizeShape(path)
        let corners = Self.detectCorners(path)

        let startLetters = keys.keys.filter { distance($0, start) <= Self.endpointReach }
        let endLetters = keys.keys.filter { distance($0, end) <= Self.endpointReach }
        guard !startLetters.isEmpty, !endLetters.isEmpty else { return [] }

        var best: [String: Double] = [:]

        func evaluate(word: String, collapsed: [Character], frequencyBonus: Double) {
            guard collapsed.count >= 2 else { return }
            let keyPoints = collapsed.compactMap { keys[$0] }
            guard keyPoints.count == collapsed.count else { return }

            let idealLength = Self.length(keyPoints)
            if userLength > 1.5 {
                if idealLength < userLength * 0.28 || idealLength > userLength * 2.8 { return }
            }

            guard let first = collapsed.first, let last = collapsed.last else { return }
            let startErr = distance(first, start)
            let endErr = distance(last, end)
            guard startErr <= Self.endpointReach, endErr <= Self.endpointReach else { return }

            guard let waypointErr = monotonicWaypointError(keyPoints, along: path) else { return }

            let ideal = Self.resample(keyPoints, Self.samples)
            let dtwLoc = Self.bandedDTW(path, ideal, band: Self.dtwBand)
            let normIdeal = Self.normalizeShape(ideal)
            let shapeErr = Self.meanDistance(normPath, normIdeal)
            let cornerErr = Self.cornerPenalty(corners: corners, keyPoints: keyPoints)

            let score = dtwLoc * 1.0
                + shapeErr * 1.15
                + (startErr + endErr) * 0.55
                + waypointErr * 0.35
                + cornerErr * 0.55
                - frequencyBonus

            if score < best[word] ?? .infinity {
                best[word] = score
            }
        }

        // 1. User's personal dictionary (always prioritized if geometrically close).
        for own in ownWords {
            let collapsed = Self.collapsedLetters(own)
            guard collapsed.count >= 2 else { continue }
            evaluate(word: own, collapsed: collapsed, frequencyBonus: 0.42)
        }

        // 2. Pre-indexed frequency-ranked English lexicon (~0.5–1.5 ms total).
        if usesEnglishLexicon {
            let model = TypingLanguageModel.shared
            for first in startLetters {
                for last in endLetters {
                    for entry in model.swipeCandidates(first: first, last: last) {
                        evaluate(word: entry.word, collapsed: entry.collapsed, frequencyBonus: entry.frequencyBonus)
                    }
                }
            }
        }

        // 3. System dictionary fallback for non-English languages or rare words
        //    missing from the core lexicon.
        let topScore = best.values.min() ?? .infinity
        if !usesEnglishLexicon || topScore > 0.78 {
            searchSystemCompletions(
                path: path,
                start: start,
                end: end,
                evaluate: evaluate
            )
        }

        return best
            .sorted { ($0.value, $0.key) < ($1.value, $1.key) }
            .prefix(limit)
            .map(\.key)
    }

    // MARK: - System Dictionary Fallback

    private func searchSystemCompletions(
        path: [CGPoint],
        start: CGPoint,
        end: CGPoint,
        evaluate: (String, [Character], Double) -> Void
    ) {
        var queue = keys.keys.sorted()
            .map { (prefix: String($0), cost: distance($0, start)) }
            .filter { $0.cost < 1.3 }
        var lookups = 0
        while !queue.isEmpty, lookups < Self.maxFallbackLookups {
            let next = queue.indices.min {
                (queue[$0].cost + Double(queue[$0].prefix.count) * 0.1)
                    < (queue[$1].cost + Double(queue[$1].prefix.count) * 0.1)
            }!
            let prefix = queue.remove(at: next).prefix
            lookups += 1
            let found = completions(prefix)
            for (rank, word) in found.enumerated() {
                let collapsed = Self.collapsedLetters(word)
                guard collapsed.count >= 2, let last = collapsed.last, distance(last, end) <= Self.endpointReach else { continue }
                let bonus = max(0, 0.18 - Double(prefix.count - 1) * 0.03 - Double(rank) * 0.008)
                evaluate(word, collapsed, bonus)
            }
            guard found.count >= 20, prefix.count < 5 else { continue }
            for letter in keys.keys.sorted() {
                let longer = prefix + String(letter)
                let pts = Self.collapsedLetters(longer).compactMap { keys[$0] }
                guard let err = monotonicWaypointError(pts, along: path) else { continue }
                queue.append((longer, err))
            }
        }
    }

    // MARK: - Geometry & Alignment

    static func letters(_ word: String) -> [Character] {
        word.lowercased().folding(options: .diacriticInsensitive, locale: nil).filter { ("a"..."z").contains($0) }.map { $0 }
    }

    private static func collapsedLetters(_ word: String) -> [Character] {
        var result: [Character] = []
        for ch in letters(word) where ch != result.last {
            result.append(ch)
        }
        return result
    }

    private func distance(_ letter: Character, _ point: CGPoint) -> Double {
        keys[letter].map { Double(hypot($0.x - point.x, $0.y - point.y)) } ?? .infinity
    }

    /// Removes micro-jitter points and lightly smooths the swipe while keeping
    /// the exact touch-down start and lift-off end points intact.
    private static func preprocess(_ raw: [CGPoint]) -> [CGPoint] {
        guard raw.count > 2 else { return raw }
        var deduped: [CGPoint] = [raw[0]]
        for point in raw.dropFirst() {
            if hypot(point.x - deduped.last!.x, point.y - deduped.last!.y) >= 0.06 {
                deduped.append(point)
            }
        }
        if deduped.last != raw.last, let last = raw.last {
            deduped.append(last)
        }
        guard deduped.count > 3 else { return deduped }
        var smoothed = deduped
        for i in 1..<(deduped.count - 1) {
            smoothed[i] = CGPoint(
                x: (deduped[i - 1].x + 2 * deduped[i].x + deduped[i + 1].x) * 0.25,
                y: (deduped[i - 1].y + 2 * deduped[i].y + deduped[i + 1].y) * 0.25
            )
        }
        return smoothed
    }

    private static func length(_ points: [CGPoint]) -> CGFloat {
        zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    /// Translates centroid to origin and scales by max bounding dimension.
    private static func normalizeShape(_ points: [CGPoint]) -> [CGPoint] {
        guard !points.isEmpty else { return [] }
        var sumX: CGFloat = 0, sumY: CGFloat = 0
        var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
        for p in points {
            sumX += p.x; sumY += p.y
            if p.x < minX { minX = p.x }; if p.x > maxX { maxX = p.x }
            if p.y < minY { minY = p.y }; if p.y > maxY { maxY = p.y }
        }
        let cx = sumX / CGFloat(points.count)
        let cy = sumY / CGFloat(points.count)
        let scale = max(max(maxX - minX, maxY - minY), 1.0)
        return points.map { CGPoint(x: ($0.x - cx) / scale, y: ($0.y - cy) / scale) }
    }

    /// Banded Dynamic Time Warping distance normalized by sample count.
    /// Tolerates curved trajectories and local speed variations while strictly
    /// preserving monotonic order and endpoint alignment.
    private static func bandedDTW(_ a: [CGPoint], _ b: [CGPoint], band: Int) -> Double {
        let n = a.count
        guard n == b.count, n > 0 else { return .infinity }
        var prev = [Double](repeating: .infinity, count: n)
        var curr = [Double](repeating: .infinity, count: n)

        for i in 0..<n {
            let jStart = max(0, i - band)
            let jEnd = min(n - 1, i + band)
            for j in jStart...jEnd {
                let d = Double(hypot(a[i].x - b[j].x, a[i].y - b[j].y))
                let weight = (i < 2 || i >= n - 2) ? 1.5 : 1.0
                let step = d * weight
                if i == 0 && j == 0 {
                    curr[j] = step
                } else {
                    var bestPrev = Double.infinity
                    if i > 0, prev[j] < bestPrev { bestPrev = prev[j] }
                    if j > jStart, curr[j - 1] < bestPrev { bestPrev = curr[j - 1] }
                    if i > 0, j > 0, prev[j - 1] < bestPrev { bestPrev = prev[j - 1] }
                    curr[j] = step + bestPrev
                }
            }
            swap(&prev, &curr)
            for j in jStart...jEnd { curr[j] = .infinity }
        }
        return prev[n - 1] / Double(n)
    }

    private static func meanDistance(_ a: [CGPoint], _ b: [CGPoint]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        var sum = 0.0
        for i in a.indices {
            sum += Double(hypot(a[i].x - b[i].x, a[i].y - b[i].y))
        }
        return sum / Double(a.count)
    }

    /// Walks candidate key points monotonically along the path and returns the
    /// mean distance to each letter's closest pass (or nil if any letter is
    /// missed beyond `waypointReach`).
    private func monotonicWaypointError(_ keyPoints: [CGPoint], along path: [CGPoint]) -> Double? {
        var from = 0
        var total = 0.0
        for key in keyPoints {
            var index = from
            while index < path.count, Double(hypot(path[index].x - key.x, path[index].y - key.y)) > Self.waypointReach {
                index += 1
            }
            guard index < path.count else { return nil }
            var near = Double(hypot(path[index].x - key.x, path[index].y - key.y))
            while index + 1 < path.count {
                let following = Double(hypot(path[index + 1].x - key.x, path[index + 1].y - key.y))
                guard following <= near else { break }
                near = following
                index += 1
            }
            total += near
            from = index
        }
        return total / Double(keyPoints.count)
    }

    /// Finds interior turning points (> ~55° bend) along the resampled path so
    /// words that ignore an explicit detour corner are penalized.
    private static func detectCorners(_ path: [CGPoint]) -> [CGPoint] {
        guard path.count >= 7 else { return [] }
        let step = 3
        var corners: [CGPoint] = []
        var i = step
        while i < path.count - step {
            let v1 = CGPoint(x: path[i].x - path[i - step].x, y: path[i].y - path[i - step].y)
            let v2 = CGPoint(x: path[i + step].x - path[i].x, y: path[i + step].y - path[i].y)
            let len1 = hypot(v1.x, v1.y)
            let len2 = hypot(v2.x, v2.y)
            if len1 >= 0.35, len2 >= 0.35 {
                let cosAngle = (v1.x * v2.x + v1.y * v2.y) / (len1 * len2)
                if cosAngle < 0.55 {
                    corners.append(path[i])
                    i += step // skip past this corner before looking for the next
                    continue
                }
            }
            i += 1
        }
        return corners
    }

    private static func cornerPenalty(corners: [CGPoint], keyPoints: [CGPoint]) -> Double {
        guard !corners.isEmpty else { return 0 }
        var penalty = 0.0
        for corner in corners {
            var nearest = Double.infinity
            for key in keyPoints {
                let d = Double(hypot(corner.x - key.x, corner.y - key.y))
                if d < nearest { nearest = d }
            }
            if nearest > 1.05 {
                penalty += nearest - 1.05
            }
        }
        return penalty / Double(max(1, corners.count))
    }

    /// The same line as evenly spaced points.
    static func resample(_ points: [CGPoint], _ count: Int) -> [CGPoint] {
        guard let first = points.first else { return [] }
        var lengths: [CGFloat] = [0]
        for (a, b) in zip(points, points.dropFirst()) { lengths.append(lengths.last! + hypot(b.x - a.x, b.y - a.y)) }
        guard let total = lengths.last, total > 0 else { return Array(repeating: first, count: count) }
        var segment = 0
        return (0..<count).map { step in
            let target = total * CGFloat(step) / CGFloat(count - 1)
            while segment < points.count - 2, lengths[segment + 1] < target { segment += 1 }
            let span = lengths[segment + 1] - lengths[segment]
            let part = span > 0 ? min(1, (target - lengths[segment]) / span) : 0
            let a = points[segment], b = points[segment + 1]
            return CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part)
        }
    }
}
