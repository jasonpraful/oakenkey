// Draws ios/TinyASRApp/Resources/paste-guide.mp4, the silent film that shows how to
// let Oakenkey read copied text. Needs ffmpeg. Run from the repository root:
//   swift scripts/make-paste-guide.swift
import AppKit

let size = CGSize(width: 800, height: 600), fps = 30.0, duration = 7.5
let output = "ios/TinyASRApp/Resources/paste-guide.mp4"
let blue = NSColor(red: 0, green: 0.533, blue: 1, alpha: 1)

func ease(_ time: Double, _ from: Double, _ to: Double) -> CGFloat {
    let t = min(max((time - from) / (to - from), 0), 1)
    return CGFloat(t * t * (3 - 2 * t))
}

func draw(_ string: String, at point: CGPoint, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .black, align: CGFloat = 0) {
    let text = NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
    text.draw(at: CGPoint(x: point.x - text.size().width * align, y: point.y - text.size().height / 2))
}

func box(_ rect: CGRect, _ radius: CGFloat, _ color: NSColor) {
    color.setFill()
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
}

func chevron(_ x: CGFloat, _ y: CGFloat, _ direction: CGFloat = 1, color: NSColor = .tertiaryLabelColor) {
    let path = NSBezierPath()
    path.move(to: CGPoint(x: x - 6 * direction, y: y - 11))
    path.line(to: CGPoint(x: x + 5 * direction, y: y))
    path.line(to: CGPoint(x: x - 6 * direction, y: y + 11))
    path.lineWidth = 4
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    color.setStroke()
    path.stroke()
}

func page(_ title: String, rows: [(String, String?)], x: CGFloat, pressed: Int?, checked: Int? = nil) {
    NSColor(red: 0.949, green: 0.949, blue: 0.969, alpha: 1).setFill()
    CGRect(x: x, y: 130, width: size.width, height: size.height).fill()
    chevron(x + 48, 185, -1, color: .black)
    draw(title, at: CGPoint(x: x + 400, y: 185), size: 34, weight: .semibold, align: 0.5)
    let top: CGFloat = 240, height: CGFloat = 96
    box(CGRect(x: x + 36, y: top, width: 728, height: height * CGFloat(rows.count)), 32, .white)
    for (index, row) in rows.enumerated() {
        let y = top + height * CGFloat(index)
        if index == pressed { box(CGRect(x: x + 42, y: y + 5, width: 716, height: height - 10), 26, NSColor(white: 0.88, alpha: 1)) }
        if index > 0 {
            NSColor(white: 0.88, alpha: 1).setFill()
            CGRect(x: x + 68, y: y, width: 664, height: 2).fill()
        }
        draw(row.0, at: CGPoint(x: x + 68, y: y + height / 2), size: 34)
        if let value = row.1 {
            draw(value, at: CGPoint(x: x + 696, y: y + height / 2), size: 32, color: .gray, align: 1)
            chevron(x + 722, y + height / 2, color: NSColor(white: 0.7, alpha: 1))
        }
        if index == checked {
            let tick = NSBezierPath()
            tick.move(to: CGPoint(x: x + 694, y: y + 50))
            tick.line(to: CGPoint(x: x + 704, y: y + 62))
            tick.line(to: CGPoint(x: x + 724, y: y + 32))
            tick.lineWidth = 5
            tick.lineCapStyle = .round
            tick.lineJoinStyle = .round
            blue.setStroke()
            tick.stroke()
        }
    }
}

func frame(_ t: Double) {
    let slide = ease(t, 2.2, 2.6)
    let allowed = t > 4.7
    page("Oakenkey", rows: [("Keyboards", ""), ("Paste from Other Apps", "Ask")], x: -slide * 260, pressed: (2.0...2.5).contains(t) ? 1 : nil)
    if slide > 0 {
        page("Paste from Other Apps", rows: [("Ask", nil), ("Deny", nil), ("Allow", nil)], x: size.width * (1 - slide),
             pressed: (4.5...4.8).contains(t) ? 2 : nil, checked: allowed ? 2 : 0)
    }

    // What to do, on the app's oak colour.
    NSColor(red: 0.835, green: 0.639, blue: 0.380, alpha: 1).setFill()
    CGRect(x: 0, y: 0, width: size.width, height: 130).fill()
    let ink = NSColor(red: 0.165, green: 0.098, blue: 0.012, alpha: 1)
    let caption = allowed ? "Done. Go back to Oakenkey." : t < 2.4 ? "1.  Tap Paste from Other Apps" : "2.  Tap Allow"
    draw(caption, at: CGPoint(x: 400, y: 65), size: 46, weight: .bold, color: ink, align: 0.5)

    // The finger.
    let move = ease(t, 0.7, 1.7), second = ease(t, 2.9, 4.2)
    let first = CGPoint(x: 620 - 120 * move, y: 560 - 176 * move)
    let finger = CGPoint(x: first.x - 200 * second, y: first.y + 96 * second)
    let press = max(1 - abs(t - 2.1) / 0.2, 1 - abs(t - 4.6) / 0.2, 0)
    let radius = 38 - 9 * CGFloat(press)
    let alpha = ease(t, 0.3, 0.7) * (1 - ease(t, 5.2, 5.6))
    let circle = CGRect(x: finger.x - radius, y: finger.y - radius, width: radius * 2, height: radius * 2)
    box(circle, radius, NSColor(white: 0.15, alpha: (0.28 + 0.2 * CGFloat(press)) * alpha))
    NSColor.white.withAlphaComponent(0.9 * alpha).setStroke()
    let ring = NSBezierPath(ovalIn: circle)
    ring.lineWidth = 4
    ring.stroke()
}

let ffmpeg = Process(), pipe = Pipe()
ffmpeg.executableURL = URL(fileURLWithPath: "/usr/bin/env")
ffmpeg.arguments = ["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", "800x600", "-r", "30", "-i", "-",
                    "-c:v", "libx264", "-preset", "slow", "-crf", "22", "-pix_fmt", "yuv420p", "-movflags", "+faststart", output]
ffmpeg.standardInput = pipe
try ffmpeg.run()
for index in 0..<Int(duration * fps) {
    let context = CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 3200,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.translateBy(x: 0, y: 600)
    context.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    frame(Double(index) / fps)
    pipe.fileHandleForWriting.write(Data(bytes: context.data!, count: 3200 * 600))
}
try pipe.fileHandleForWriting.close()
ffmpeg.waitUntilExit()
