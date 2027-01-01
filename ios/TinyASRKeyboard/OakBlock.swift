import SwiftUI

enum OakBlockMetrics {
    static let height: CGFloat = 62
    /// The front of the block, seen below its face when the key is up.
    static let wall: CGFloat = 6
    static let radius: CGFloat = 11

    /// Locked on, like a push switch that stays part way down.
    static let latched: CGFloat = 2.8
    static let pressed: CGFloat = 4.4
    /// Held to talk: the last bit of travel.
    static let seated: CGFloat = 5.2
    /// How much lower the pressed end sits than the middle.
    static let tilt: CGFloat = 0.7
}

/// A block of oak in a slot cut into the keyboard, lit from above.
///
/// The slot never moves. The block slides down into it, so its front disappears
/// behind the slot's lower lip, a dark gap opens above it, and the slot's upper
/// lip throws a shadow across its face.
struct OakBlock<Face: View>: View {
    let depth: CGFloat
    /// -1 when pressed at the left end, 1 at the right.
    let tilt: CGFloat
    @ViewBuilder let face: Face

    private typealias Metrics = OakBlockMetrics

    var body: some View {
        let slot = RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
        let shade = Color(uiColor: OakPalette.shade)
        let sunk = min(max(depth / Metrics.seated, 0), 1)
        ZStack(alignment: .top) {
            // The lower lip of the slot catches light once the block is below it.
            slot.fill(Color(uiColor: OakPalette.lip))
                .offset(y: 0.8)
                .opacity(sunk)
            slot.fill(Color(uiColor: OakPalette.slot))
                .shadow(color: .black.opacity(0.30 * (1 - sunk)), radius: 1, y: 1)
                .shadow(color: .black.opacity(0.20 * (1 - sunk)), radius: 3, y: 2.5)

            block(slot, sunk: sunk)
                .modifier(Sink(depth: depth, tilt: tilt * Metrics.tilt))
                .clipShape(SlotOpening(radius: Metrics.radius))

            LinearGradient(
                stops: [
                    .init(color: shade.opacity(0.55), location: 0),
                    .init(color: shade.opacity(0.30), location: 0.09),
                    .init(color: shade.opacity(0), location: 0.26),
                ],
                startPoint: .top, endPoint: .bottom
            )
            .clipShape(slot)
            .opacity(sunk)
            .allowsHitTesting(false)
        }
        .frame(height: Metrics.height)
    }

    private func block(_ shape: RoundedRectangle, sunk: CGFloat) -> some View {
        ZStack(alignment: .top) {
            shape.fill(LinearGradient(
                stops: [
                    .init(color: Color(uiColor: OakPalette.wall), location: 0.88),
                    .init(color: Color(uiColor: OakPalette.wallFoot), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            ))

            face
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background { OakSurface() }
                .overlay { Color(uiColor: OakPalette.shade).opacity(0.07 * sunk).allowsHitTesting(false) }
                .clipShape(shape)
                .overlay { edges(shape, sunk: sunk).allowsHitTesting(false) }
                .frame(height: Metrics.height - Metrics.wall)
        }
    }

    /// The edge is sanded round, so light rolls off it. Bright along the top,
    /// nothing on the sides, and a faint glint where the face turns down.
    private func edges(_ shape: RoundedRectangle, sunk: CGFloat) -> some View {
        ZStack {
            shape.stroke(Color(uiColor: OakPalette.shade).opacity(0.34), lineWidth: 3)
                .blur(radius: 2)
                .mask(LinearGradient(
                    colors: [.clear, .black.opacity(0.5), .black],
                    startPoint: .top, endPoint: .bottom
                ))
            shape.stroke(.white.opacity(0.5), lineWidth: 3)
                .blur(radius: 1.6)
                .mask(LinearGradient(
                    stops: [.init(color: .black, location: 0), .init(color: .clear, location: 0.3)],
                    startPoint: .top, endPoint: .bottom
                ))
                // The slot's upper lip blocks the light once the block is down.
                .opacity(1 - 0.75 * sunk)
            shape.strokeBorder(LinearGradient(
                stops: [
                    .init(color: .white.opacity(0.55), location: 0),
                    .init(color: .white.opacity(0), location: 0.16),
                    .init(color: .white.opacity(0), location: 0.86),
                    .init(color: .white.opacity(0.3), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            ), lineWidth: 0.7)
        }
        .clipShape(shape)
    }
}

/// Seen from slightly in front, going down looks like moving down. Tilting
/// lowers one end and lifts the other, and keeps the sides upright.
private struct Sink: GeometryEffect {
    var depth: CGFloat
    var tilt: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(depth, tilt) }
        set { (depth, tilt) = (newValue.first, newValue.second) }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard size.width > 0 else { return ProjectionTransform() }
        let slope = tilt * 2 / size.width
        return ProjectionTransform(CGAffineTransform(
            a: 1, b: slope, c: 0, d: 1, tx: 0, ty: depth - slope * size.width / 2
        ))
    }
}

/// Open at the top, so the block can spring a little above the slot.
private struct SlotOpening: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(
            bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous
        )
        .path(in: CGRect(x: rect.minX, y: rect.minY - 6, width: rect.width, height: rect.height + 6))
    }
}

/// Bare wood: a slight crown, and the short dark pores that make oak look like oak.
private struct OakSurface: View {
    var body: some View {
        ZStack {
            Color(uiColor: OakPalette.face)
            LinearGradient(
                stops: [
                    .init(color: .white.opacity(0.16), location: 0),
                    .init(color: .white.opacity(0.03), location: 0.4),
                    .init(color: .black.opacity(0.09), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            OakPores().stroke(
                Color(uiColor: OakPalette.grain).opacity(0.30),
                style: StrokeStyle(lineWidth: 0.5, lineCap: .round)
            )
        }
    }
}

private struct OakPores: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        // The same pores every time, or the wood would shimmer as it redraws.
        var seed: UInt32 = 7
        func next() -> CGFloat {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return CGFloat(seed >> 8) / CGFloat(1 << 24)
        }
        for _ in 0..<Int(rect.width * 0.9) {
            let start = CGPoint(x: next() * rect.width, y: 3 + next() * (rect.height - 6))
            path.move(to: start)
            path.addLine(to: CGPoint(x: start.x + 1 + next() * next() * 9, y: start.y + (next() - 0.5) * 0.2))
        }
        return path
    }
}

/// The growth rings. Broad and fine lines alternate, and each has a light side,
/// so they read as texture and not as drawing. They fade out behind the label.
struct OakGrainLines: View {
    let swell: CGFloat
    /// Where the lines start to show, from 0 to 1 across the key.
    let clearing: CGFloat

    var body: some View {
        let broad = OakGrain(swell: swell, lines: [-5, -2, 1, 4], hasKnot: true)
        let fine = OakGrain(swell: swell, lines: [-4, -3, -1, 2, 3, 5], hasKnot: false)
        ZStack {
            broad.stroke(.white.opacity(0.20), lineWidth: 0.9).offset(y: 1.1)
            broad.stroke(Color(uiColor: OakPalette.grain), lineWidth: 1.5)
            fine.stroke(Color(uiColor: OakPalette.grain).opacity(0.62), lineWidth: 0.8)
        }
        .mask(LinearGradient(
            stops: [
                .init(color: .black.opacity(0.14), location: 0),
                .init(color: .black.opacity(0.14), location: clearing),
                .init(color: .black.opacity(0.85), location: clearing + 0.2),
            ],
            startPoint: .leading, endPoint: .trailing
        ))
    }
}

/// Grain lines running along the key and around one knot. `swell` opens and
/// closes them, which makes the wood itself the level meter.
private struct OakGrain: Shape {
    var swell: CGFloat
    let lines: [Int]
    let hasKnot: Bool

    var animatableData: CGFloat {
        get { swell }
        set { swell = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let mid = rect.midY
        let knot = rect.width * 0.72
        let scale = rect.height / 100 * swell * 1.5
        for line in lines {
            let n = CGFloat(line)
            let side: CGFloat = line > 0 ? 1 : -1
            var points: [CGPoint] = []
            var x: CGFloat = 0
            while x <= rect.width + 8 {
                let around = exp(-pow((x - knot) / 44, 2))
                let drift = exp(-pow((x - rect.width * 0.25) / 70, 2)) * 4 * sin(n * 1.7 + x / 30)
                let y = n * 9 + side * around * (20 - abs(n) * 2.5) + drift
                points.append(CGPoint(x: x, y: mid + y * scale))
                x += 4
            }
            path.addLines(points)
        }
        guard hasKnot else { return path }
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
    static let face = dynamic(light: (0.835, 0.639, 0.380), dark: (0.796, 0.588, 0.322))
    static let wall = dynamic(light: (0.655, 0.455, 0.212), dark: (0.545, 0.365, 0.153))
    static let wallFoot = dynamic(light: (0.455, 0.290, 0.106), dark: (0.345, 0.212, 0.071))
    /// Inside the slot, where no light reaches.
    static let slot = dynamic(light: (0.470, 0.474, 0.502), dark: (0.035, 0.035, 0.035))
    /// The plate's edge below the slot, where it faces the light.
    static let lip = dynamic(light: (0.965, 0.967, 0.980), dark: (0.230, 0.230, 0.230))
    /// Shadow on wood is deep brown. Black would turn it grey.
    static let shade = UIColor(red: 0.180, green: 0.090, blue: 0.015, alpha: 1)
    static let grain = UIColor(red: 0.435, green: 0.271, blue: 0.078, alpha: 0.6)
    static let ink = UIColor(red: 0.165, green: 0.098, blue: 0.012, alpha: 1)

    private static func dynamic(
        light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)
    ) -> UIColor {
        UIColor { traits in
            let (red, green, blue) = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: red, green: green, blue: blue, alpha: 1)
        }
    }
}
