import CoreGraphics
import Foundation

/// Finds the word drawn by sliding over the letters.
///
/// The words come from the system dictionary, which offers up to twenty likely
/// words for any beginning, best first. So only beginnings that lie under the
/// finger are looked up, and no word list ships with the keyboard.
struct SwipeDecoder {
    /// Up to twenty words that start with this, most likely first.
    let completions: (String) -> [String]
    /// Centres of the letter keys, measured in key widths.
    let keys: [Character: CGPoint]

    private static let samples = 40
    private static let maxLookups = 50
    /// How far from the line a letter may be, in key widths.
    private static let reach: CGFloat = 1.6

    func words(for touches: [CGPoint], limit: Int = 4) -> [String] {
        let path = Self.resample(touches, Self.samples)
        guard path.count == Self.samples, let start = path.first, let end = path.last else { return [] }

        var best: [String: Double] = [:]
        var queue = keys.keys.sorted()
            .map { (prefix: String($0), cost: distance($0, start)) }
            .filter { $0.cost < 1.3 }
        var lookups = 0
        while !queue.isEmpty, lookups < Self.maxLookups {
            // Nearest beginning first, short ones before long.
            let next = queue.indices.min { priority(queue[$0]) < priority(queue[$1]) }!
            let prefix = queue.remove(at: next).prefix
            lookups += 1
            let found = completions(prefix)
            for (rank, word) in found.enumerated() {
                let letters = Self.letters(word)
                guard letters.count > 1, let last = letters.last, distance(last, end) < 1.4, follows(letters, path) else { continue }
                // A word offered for a short beginning is a common one.
                let rarity = Double(prefix.count - 1) * 0.1 + Double(rank) * 0.015
                let score = mismatch(letters, path) + rarity
                if score < best[word] ?? .infinity { best[word] = score }
            }
            // Fewer than twenty means nothing was left out.
            guard found.count >= 20, prefix.count < 6 else { continue }
            for letter in keys.keys.sorted() {
                let longer = prefix + String(letter)
                guard let off = opening(Self.letters(longer), path) else { continue }
                queue.append((longer, off))
            }
        }
        return best.sorted { ($0.value, $0.key) < ($1.value, $1.key) }.prefix(limit).map(\.key)
    }

    static func letters(_ word: String) -> [Character] {
        word.lowercased().folding(options: .diacriticInsensitive, locale: nil).filter { ("a"..."z").contains($0) }.map { $0 }
    }

    private func distance(_ letter: Character, _ point: CGPoint) -> Double {
        keys[letter].map { Double(hypot($0.x - point.x, $0.y - point.y)) } ?? .infinity
    }

    private func priority(_ item: (prefix: String, cost: Double)) -> Double {
        item.cost + Double(item.prefix.count) * 0.1
    }

    /// How far the beginning of the line is from these letters. Nil when they do
    /// not lie on it in order.
    private func opening(_ letters: [Character], _ path: [CGPoint]) -> Double? {
        guard follows(letters, path) else { return nil }
        let points = letters.compactMap { keys[$0] }
        let length = Self.length(points), total = Self.length(path)
        let count = min(path.count, max(2, Int((length / max(total, 0.1) * CGFloat(path.count - 1)).rounded()) + 1))
        let ideal = Self.resample(points, count)
        return zip(path, ideal).reduce(0.0) { $0 + Double(hypot($1.0.x - $1.1.x, $1.0.y - $1.1.y)) } / Double(count)
    }

    private static func length(_ points: [CGPoint]) -> CGFloat {
        zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    /// Walks the line once, letter by letter.
    private func follows(_ letters: [Character], _ path: [CGPoint]) -> Bool {
        var from = 0
        for letter in letters {
            guard let key = keys[letter] else { return false }
            var index = from
            while index < path.count, hypot(path[index].x - key.x, path[index].y - key.y) > Self.reach { index += 1 }
            guard index < path.count else { return false }
            // On to the closest point of this pass over the key.
            var near = hypot(path[index].x - key.x, path[index].y - key.y)
            while index + 1 < path.count {
                let following = hypot(path[index + 1].x - key.x, path[index + 1].y - key.y)
                guard following <= near else { break }
                near = following
                index += 1
            }
            from = index
        }
        return true
    }

    /// Average distance between the drawn line and the word's own line.
    private func mismatch(_ letters: [Character], _ path: [CGPoint]) -> Double {
        let ideal = Self.resample(letters.compactMap { keys[$0] }, Self.samples)
        guard ideal.count == path.count else { return .infinity }
        var total = 0.0, weights = 0.0
        for index in path.indices {
            // The ends are where people aim.
            let weight = index < 3 || index >= path.count - 3 ? 2.0 : 1.0
            total += Double(hypot(path[index].x - ideal[index].x, path[index].y - ideal[index].y)) * weight
            weights += weight
        }
        return total / weights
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
