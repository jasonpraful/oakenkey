import SwiftUI
import UIKit

enum KeyPage {
    case letters, numbers, symbols, emoji
}

enum KeyboardMetrics {
    static let keyHeight: CGFloat = 44
    static let rowGap: CGFloat = 11
    static let keyGap: CGFloat = 6
    /// Three rows of keys. Emoji, history and live words use the same space.
    static let contentHeight = keyHeight * 3 + rowGap * 2
}

/// The three character rows. The bottom row belongs to the keyboard, because
/// the oak key stays put while this area changes.
///
/// Keycaps are rendered once in SwiftUI while a multi-touch UIKit surface
/// handles all touches, rollover, highlights, delete repeat, and swipe trails
/// with zero SwiftUI diffing during fast typing.
struct TypingKeysView: View {
    @Binding var page: KeyPage
    let assistant: TypingAssistant
    let rollover: KeyboardRollover
    let onInsertText: (String) -> Void
    let onDelete: (DeletionUnit) -> Void
    var swipes = false
    var onSwipe: ([String]) -> Void = { _ in }

    @State private var shift: KeyTouchEngine.ShiftState = .off
    @State private var externalCapital = false
    @Environment(\.keyTick) private var keyTick

    var body: some View {
        VStack(spacing: KeyboardMetrics.rowGap) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(spacing: KeyboardMetrics.keyGap) {
                    ForEach(row, id: \.self) { key in
                        keyCap(key)
                    }
                }
                .padding(.horizontal, page == .letters && index == 1 ? KeyHitGrid.middleInset : 0)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .overlay {
            KeyTouchPad(
                page: page,
                swipes: swipes,
                wantsCapital: externalCapital,
                capitalizesEverything: assistant.capitalizesEverything,
                usesDynamicHitTargets: { assistant.options.corrects },
                prefixProvider: { assistant.activeWordPrefix },
                rollover: rollover,
                onKeyTick: { keyTick() },
                onInsertText: onInsertText,
                onDelete: onDelete,
                onPageChange: { page = $0 },
                onShiftChange: { shift = $0 },
                onSwipe: { points, width, shiftState in
                    decodeSwipe(points, width: width, shift: shiftState)
                }
            )
        }
        .task(id: swipes) { if swipes { await assistant.warmUpSwiping() } }
        .onReceive(assistant.$wantsCapital) { capital in
            externalCapital = capital
            if shift != .locked { shift = capital ? .on : .off }
        }
    }

    // MARK: - Swiping

    private func decodeSwipe(_ touches: [CGPoint], width: CGFloat, shift: KeyTouchEngine.ShiftState) -> Bool {
        let keyPitch = (width + KeyboardMetrics.keyGap) / 10
        let rowPitch = KeyboardMetrics.keyHeight + KeyboardMetrics.rowGap
        guard keyPitch > 0, rowPitch > 0, !touches.isEmpty else { return false }
        let centers = Self.centers(width: width).mapValues {
            CGPoint(x: $0.x / keyPitch, y: $0.y / rowPitch)
        }
        let points = touches.map {
            CGPoint(x: $0.x / keyPitch, y: ($0.y - KeyHitGrid.thumbParallaxY) / rowPitch)
        }
        let words = assistant.swipeWords(points, keys: centers)
        guard !words.isEmpty else { return false }
        onSwipe(words.map { word in
            switch shift {
            case .off: return word
            case .on: return assistant.capitalizesEverything ? word.uppercased() : word.prefix(1).uppercased() + word.dropFirst()
            case .locked: return word.uppercased()
            }
        })
        return true
    }

    /// Where the letters are, matching the rows laid out above.
    static func centers(width: CGFloat) -> [Character: CGPoint] {
        KeyHitGrid(page: .letters, width: width).letterCenters
    }

    private var rows: [[String]] {
        KeyHitGrid.rowLabels(for: page)
    }

    @ViewBuilder
    private func keyCap(_ key: String) -> some View {
        switch key {
        case "shift":
            Image(systemName: shift == .locked ? "capslock.fill" : shift == .on ? "shift.fill" : "shift")
                .modifier(KeyCapVisual(kind: .function, width: KeyHitGrid.sideKeyWidth, height: KeyboardMetrics.keyHeight))
        case "delete":
            Image(systemName: "delete.left")
                .modifier(KeyCapVisual(kind: .function, width: KeyHitGrid.sideKeyWidth, height: KeyboardMetrics.keyHeight))
        case "#+=":
            Text("#+=")
                .modifier(KeyCapVisual(kind: .function, width: KeyHitGrid.sideKeyWidth, height: KeyboardMetrics.keyHeight))
        case "123":
            Text("123")
                .modifier(KeyCapVisual(kind: .function, width: KeyHitGrid.sideKeyWidth, height: KeyboardMetrics.keyHeight))
        default:
            Text(display(key))
                .modifier(KeyCapVisual(kind: .character, width: nil, height: KeyboardMetrics.keyHeight))
        }
    }

    private func display(_ key: String) -> String {
        guard page == .letters else { return key }
        return shift == .off ? key : key.uppercased()
    }
}

// MARK: - Multi-Touch UIKit Surface

private struct KeyTouchPad: UIViewRepresentable {
    let page: KeyPage
    let swipes: Bool
    let wantsCapital: Bool
    let capitalizesEverything: Bool
    let usesDynamicHitTargets: () -> Bool
    let prefixProvider: () -> String
    let rollover: KeyboardRollover
    let onKeyTick: @MainActor () -> Void
    let onInsertText: (String) -> Void
    let onDelete: (DeletionUnit) -> Void
    let onPageChange: (KeyPage) -> Void
    let onShiftChange: (KeyTouchEngine.ShiftState) -> Void
    let onSwipe: ([CGPoint], CGFloat, KeyTouchEngine.ShiftState) -> Bool

    func makeUIView(context: Context) -> KeyTouchPadView {
        let view = KeyTouchPadView()
        apply(to: view)
        return view
    }

    func updateUIView(_ view: KeyTouchPadView, context: Context) {
        apply(to: view)
    }

    private func apply(to view: KeyTouchPadView) {
        view.onKeyTick = onKeyTick
        view.onInsertText = onInsertText
        view.onDelete = onDelete
        view.onPageChange = onPageChange
        view.onShiftChange = onShiftChange
        view.onSwipe = onSwipe
        view.connectRollover(rollover)
        view.configure(
            page: page,
            swipes: swipes,
            wantsCapital: wantsCapital,
            capitalizesEverything: capitalizesEverything,
            usesDynamicHitTargets: usesDynamicHitTargets,
            prefixProvider: prefixProvider
        )
    }
}

@MainActor
private final class KeyTouchPadView: UIView {
    private static let firstDeleteRepeat: Duration = .milliseconds(450)
    private static let characterDeleteRepeat: Duration = .milliseconds(90)
    private static let wordDeleteRepeat: Duration = .milliseconds(220)
    private static let charactersBeforeWords = 20

    private let engine = KeyTouchEngine()
    private var highlightLayers: [CALayer] = []
    private let trailView = SwipeTrailView()
    private weak var rollover: KeyboardRollover?
    private var deleteRepeatTask: Task<Void, Never>?
    private var currentPage: KeyPage = .letters
    private var lastExternalCapital: Bool?
    private var cachedAccessibility: [UIAccessibilityElement]?

    var onKeyTick: @MainActor () -> Void = {}
    var onInsertText: (String) -> Void = { _ in }
    var onDelete: (DeletionUnit) -> Void = { _ in }
    var onPageChange: (KeyPage) -> Void = { _ in }
    var onShiftChange: (KeyTouchEngine.ShiftState) -> Void = { _ in }
    var onSwipe: ([CGPoint], CGFloat, KeyTouchEngine.ShiftState) -> Bool = { _, _, _ in false }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isMultipleTouchEnabled = true
        isExclusiveTouch = false

        trailView.frame = bounds
        trailView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        trailView.isUserInteractionEnabled = false
        addSubview(trailView)

        engine.onEvent = { [weak self] event in
            self?.handle(event)
        }
        engine.onVisualChange = { [weak self] in
            self?.syncVisuals()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        deleteRepeatTask?.cancel()
    }

    func connectRollover(_ newRollover: KeyboardRollover) {
        guard rollover !== newRollover else { return }
        rollover?.unregister(owner: self)
        rollover = newRollover
        newRollover.register(owner: self) { [weak self] in
            self?.engine.commitPendingTaps()
        }
    }

    func configure(
        page: KeyPage,
        swipes: Bool,
        wantsCapital: Bool,
        capitalizesEverything: Bool,
        usesDynamicHitTargets: @escaping () -> Bool,
        prefixProvider: @escaping () -> String
    ) {
        let pageChanged = currentPage != page
        currentPage = page
        engine.swipesEnabled = swipes
        engine.capitalizesEverything = capitalizesEverything
        engine.usesDynamicHitTargets = usesDynamicHitTargets
        engine.prefixProvider = prefixProvider
        engine.updateLayout(page: page, width: bounds.width)
        if lastExternalCapital != wantsCapital {
            lastExternalCapital = wantsCapital
            engine.setExternalCapital(wantsCapital, notify: false)
        }
        if pageChanged {
            cachedAccessibility = nil
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        engine.updateLayout(page: currentPage, width: bounds.width)
        cachedAccessibility = nil
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            stopDeleteRepeat()
            engine.cancelAllTouches()
            rollover?.unregister(owner: self)
        } else if let rollover {
            rollover.register(owner: self) { [weak self] in
                self?.engine.commitPendingTaps()
            }
        }
    }

    /// Cover the 6pt horizontal outer padding and half of the gaps above and
    /// below the character rows so there are zero dead pixels around the grid.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let expanded = bounds.inset(by: UIEdgeInsets(top: -4, left: -6, bottom: -5.5, right: -6))
        return expanded.contains(point)
    }

    // MARK: - UIKit Multi-Touch

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            engine.touchBegan(id: ObjectIdentifier(touch).hashValue, at: touch.location(in: self), time: touch.timestamp)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            engine.touchMoved(id: ObjectIdentifier(touch).hashValue, to: touch.location(in: self), time: touch.timestamp)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            engine.touchEnded(id: ObjectIdentifier(touch).hashValue, at: touch.location(in: self), time: touch.timestamp)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            engine.touchCancelled(id: ObjectIdentifier(touch).hashValue)
        }
    }

    // MARK: - Engine Events

    private func handle(_ event: KeyTouchEngine.Event) {
        switch event {
        case .touchDown:
            rollover?.willPressKey(from: self)
            onKeyTick()

        case .insertKey(let text):
            onInsertText(text)

        case .deleteStart:
            startDeleteRepeat()

        case .deleteStop:
            stopDeleteRepeat()

        case .pageChange(let next):
            onPageChange(next)

        case .shiftChanged(let state):
            cachedAccessibility = nil
            onShiftChange(state)

        case .swipeEnded(let points, let fallbackKey):
            let matched = onSwipe(points, bounds.width, engine.shift)
            if matched {
                if engine.shift == .on, !engine.capitalizesEverything {
                    engine.setExternalCapital(false)
                }
            } else if let fallbackKey {
                onInsertText(engine.display(fallbackKey))
                if engine.shift == .on, !engine.capitalizesEverything {
                    engine.setExternalCapital(false)
                }
            }
        }
    }

    private func startDeleteRepeat() {
        stopDeleteRepeat()
        onDelete(.character)
        deleteRepeatTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.firstDeleteRepeat)
            var deleted = 0
            while !Task.isCancelled, let self {
                let unit: DeletionUnit = deleted < Self.charactersBeforeWords ? .character : .word
                self.onKeyTick()
                self.onDelete(unit)
                deleted += 1
                try? await Task.sleep(for: unit == .character ? Self.characterDeleteRepeat : Self.wordDeleteRepeat)
            }
        }
    }

    private func stopDeleteRepeat() {
        deleteRepeatTask?.cancel()
        deleteRepeatTask = nil
    }

    // MARK: - Zero-Latency Highlights & Swipe Trail

    private func syncVisuals() {
        let frames = engine.highlightedFrames
        let tint = traitCollection.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.16).cgColor
            : UIColor.black.withAlphaComponent(0.14).cgColor

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        while highlightLayers.count < frames.count {
            let layer = CALayer()
            layer.cornerRadius = 7
            layer.cornerCurve = .continuous
            self.layer.insertSublayer(layer, below: trailView.layer)
            highlightLayers.append(layer)
        }
        for (index, layer) in highlightLayers.enumerated() {
            if index < frames.count {
                layer.isHidden = false
                layer.frame = frames[index]
                layer.backgroundColor = tint
            } else {
                layer.isHidden = true
            }
        }

        CATransaction.commit()

        trailView.points = engine.swipeTrail
    }

    // MARK: - VoiceOver Accessibility

    override var isAccessibilityElement: Bool {
        get { false }
        set {}
    }

    override var accessibilityElements: [Any]? {
        get {
            if let cached = cachedAccessibility { return cached }
            let elements = engine.grid.keys.map { key -> UIAccessibilityElement in
                let element = KeyAccessibilityElement(accessibilityContainer: self, keyID: key.id) { [weak self] keyID in
                    self?.activateAccessibleKey(keyID) ?? false
                }
                element.accessibilityFrameInContainerSpace = key.frame
                element.accessibilityTraits = [.button, .keyboardKey]
                switch key.id {
                case "shift":
                    element.accessibilityLabel = engine.shift == .locked ? "Caps lock on" : engine.shift == .on ? "Shift on" : "Shift"
                case "delete":
                    element.accessibilityLabel = "Delete"
                default:
                    element.accessibilityLabel = engine.display(key.id)
                }
                return element
            }
            cachedAccessibility = elements
            return elements
        }
        set {}
    }

    private func activateAccessibleKey(_ keyID: String) -> Bool {
        rollover?.willPressKey(from: self)
        onKeyTick()
        switch keyID {
        case "shift":
            let next: KeyTouchEngine.ShiftState = engine.shift == .off ? .on : .off
            engine.setExternalCapital(next == .on)
            return true
        case "delete":
            onDelete(.character)
            return true
        case "#+=":
            onPageChange(.symbols)
            return true
        case "123":
            onPageChange(.numbers)
            return true
        default:
            onInsertText(engine.display(keyID))
            if engine.shift == .on, !engine.capitalizesEverything {
                engine.setExternalCapital(false)
            }
            return true
        }
    }
}

private final class KeyAccessibilityElement: UIAccessibilityElement {
    private let keyID: String
    private let onActivate: (String) -> Bool

    init(accessibilityContainer container: Any, keyID: String, onActivate: @escaping (String) -> Bool) {
        self.keyID = keyID
        self.onActivate = onActivate
        super.init(accessibilityContainer: container)
    }

    override func accessibilityActivate() -> Bool {
        onActivate(keyID)
    }
}

/// The line under the finger. Only its recent part shows, thinning out behind.
private final class SwipeTrailView: UIView {
    var points: [CGPoint] = [] {
        didSet {
            if oldValue.isEmpty && points.isEmpty { return }
            setNeedsDisplay()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        let recent = Array(points.suffix(28))
        guard recent.count > 1, let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.setLineCap(.round)
        let baseColor = OakPalette.face
        for index in 1..<recent.count {
            let age = CGFloat(index) / CGFloat(recent.count)
            ctx.setStrokeColor(baseColor.withAlphaComponent(0.25 + 0.6 * age).cgColor)
            ctx.setLineWidth(2 + 6 * age)
            ctx.beginPath()
            ctx.move(to: recent[index - 1])
            ctx.addLine(to: recent[index])
            ctx.strokePath()
        }
    }
}

/// Static visual styling for a keycap whose touches are handled by KeyTouchPad.
private struct KeyCapVisual: ViewModifier {
    let kind: KeyButtonStyle.Kind
    let width: CGFloat?
    let height: CGFloat

    func body(content: Content) -> some View {
        content
            .font(.system(size: kind == .character ? 22 : 16, weight: kind == .character ? .regular : .medium))
            .foregroundStyle(Color(uiColor: KeyboardChrome.ink))
            .lineLimit(1)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .frame(width: width, height: height)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color(uiColor: kind == .function ? KeyboardChrome.keyFillEmphasized : KeyboardChrome.keyFill))
                    .shadow(color: kind == .function ? .clear : Color(uiColor: KeyboardChrome.keyShadow), radius: 0, y: 1)
            )
    }
}

struct KeyButtonStyle: ButtonStyle {
    enum Kind { case character, function }

    var kind: Kind = .character
    var width: CGFloat?
    var height = KeyboardMetrics.keyHeight

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(KeyFace(kind: kind, width: width, height: height, isPressed: configuration.isPressed))
    }
}

/// How a key looks, for keys that handle their own touches as well.
struct KeyFace: ViewModifier {
    let kind: KeyButtonStyle.Kind
    let width: CGFloat?
    let height: CGFloat
    let isPressed: Bool
    var playsTick = true

    @Environment(\.keyTick) private var keyTick

    func body(content: Content) -> some View {
        content
            .font(.system(size: kind == .character ? 22 : 16, weight: kind == .character ? .regular : .medium))
            .foregroundStyle(Color(uiColor: KeyboardChrome.ink))
            .lineLimit(1)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .frame(width: width, height: height)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color(uiColor: kind == .function ? KeyboardChrome.keyFillEmphasized : KeyboardChrome.keyFill))
                    .shadow(color: kind == .function ? .clear : Color(uiColor: KeyboardChrome.keyShadow), radius: 0, y: 1)
            )
            .opacity(isPressed ? 0.65 : 1)
            // Half the gap belongs to each neighbour, so a near miss still types.
            .contentShape(Rectangle().inset(by: -3))
            .onChange(of: isPressed) { _, pressed in
                if pressed, playsTick { keyTick() }
            }
    }
}

/// Neutral, because the panel behind is drawn by iOS and takes on some of the
/// app's colour. A tint of our own would clash with it.
enum KeyboardChrome {
    /// The iOS panel, as measured. Only the app's preview paints it. The keyboard has
    /// no background.
    static let previewPanel = dynamic(light: UIColor(red: 0.878, green: 0.882, blue: 0.910, alpha: 1), dark: UIColor(white: 0.125, alpha: 1))
    static let keyFill = dynamic(light: .white, dark: UIColor(white: 0.290, alpha: 1))
    /// See-through, so these keys always stay one step away from the panel.
    static let keyFillEmphasized = dynamic(
        light: UIColor(red: 0.220, green: 0.235, blue: 0.314, alpha: 0.17),
        dark: UIColor(white: 1, alpha: 0.085)
    )
    static let keyShadow = dynamic(light: UIColor(red: 0.220, green: 0.235, blue: 0.314, alpha: 0.34), dark: UIColor(white: 0, alpha: 0.5))
    static let ink = dynamic(light: UIColor(white: 0.067, alpha: 1), dark: UIColor(white: 0.965, alpha: 1))
    static let inkSecondary = dynamic(light: UIColor(red: 0.294, green: 0.298, blue: 0.333, alpha: 1), dark: UIColor(white: 0.720, alpha: 1))

    private static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }
}
