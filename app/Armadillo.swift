// SPDX-License-Identifier: GPL-2.0-only
import AppKit

// One still of the menu bar armadillo. All zero/one defaults = standing, snout at the ground.
struct Pose: Hashable {
    var x: CGFloat = 0, y: CGFloat = 0            // whole body: shake, hop
    var sx: CGFloat = 1, sy: CGFloat = 1          // belly squash
    var head: CGFloat = 0                         // degrees, + looks up
    var tongue: CGFloat = 0                       // 0...1
    var ears: CGFloat = 1                         // 0.5 droopy, 1.3 perked
    var back: CGFloat = 0, front: CGFloat = 0     // legs swung forward (+) or back (-), points
    var tail: CGFloat = 0                         // tail tip raised, points
    var asleep = false, backpack = false
    var zs = 0                                    // sleepy "z"s above the snout
    var curl: CGFloat = 0                         // 1 = rolled into a ball
}

// The shell is the battery. One color, as a template image, so macOS tints it for light and dark
// menu bars. The size never changes, so neighbouring icons stay put.
enum Armadillo {
    enum Mark { case none, charging, holding, hot }
    static let size = NSSize(width: 52, height: 22)
    private static let left: CGFloat = 6.6, right: CGFloat = 37.6, mid: CGFloat = 22.1

    // Moves repeat the same few poses, so each is drawn once per battery level.
    private struct Key: Hashable { var percent: Int, mark: Mark, pose: Pose }
    @MainActor private static var cache: [Key: NSImage] = [:]
    @MainActor static func cached(percent: Int, mark: Mark, pose: Pose) -> NSImage {
        let key = Key(percent: percent, mark: mark, pose: pose)
        if let hit = cache[key] { return hit }
        if cache.count > 300 || cache.keys.first.map({ $0.percent != percent }) ?? false { cache.removeAll() }
        let img = image(percent: percent, mark: mark, pose: pose)
        cache[key] = img
        return img
    }

    static func image(percent: Int, mark: Mark, pose: Pose = Pose()) -> NSImage {
        let img = NSImage(size: size, flipped: false) { _ in draw(percent: percent, mark: mark, pose: pose); return true }
        img.isTemplate = true
        img.accessibilityDescription = "Battery \(percent)%"
        return img
    }

    private static func shell(_ p: Pose) -> NSBezierPath {
        let b = NSBezierPath()
        b.move(to: NSPoint(x: left, y: 10.4))
        b.curve(to: NSPoint(x: mid, y: 19), controlPoint1: NSPoint(x: left, y: 15.8), controlPoint2: NSPoint(x: mid - 8.6, y: 19))
        b.curve(to: NSPoint(x: right, y: 10.4), controlPoint1: NSPoint(x: mid + 8.6, y: 19), controlPoint2: NSPoint(x: right, y: 15.8))
        b.curve(to: NSPoint(x: mid, y: 3.7), controlPoint1: NSPoint(x: right, y: 5.4), controlPoint2: NSPoint(x: mid + 8.6, y: 3.7))
        b.curve(to: NSPoint(x: left, y: 10.4), controlPoint1: NSPoint(x: mid - 8.6, y: 3.7), controlPoint2: NSPoint(x: left, y: 5.4))
        b.close()
        let t = NSAffineTransform()
        t.translateX(by: mid, yBy: 3.7); t.scaleX(by: p.sx * (1 - 0.36 * p.curl), yBy: p.sy); t.translateX(by: -mid, yBy: -3.7)
        return t.transform(b)
    }

    private static func draw(percent: Int, mark: Mark, pose p: Pose) {
        guard let ctx = NSGraphicsContext.current else { return }
        ctx.saveGraphicsState(); defer { ctx.restoreGraphicsState() }
        let move = NSAffineTransform(); move.translateX(by: p.x, yBy: p.y); move.concat()
        NSColor.black.set()

        let tail = NSBezierPath(), tx = 9 * p.curl
        tail.move(to: NSPoint(x: 8 + tx, y: 7.5))
        tail.curve(to: NSPoint(x: 1.6 + tx, y: 2.4 + p.tail), controlPoint1: NSPoint(x: 4.8 + tx, y: 6.6), controlPoint2: NSPoint(x: 3.6 + tx, y: 2.6 + p.tail))
        tail.lineWidth = 1.7; tail.lineCapStyle = .round; tail.stroke()

        for (x, swing) in [(14.2, p.back), (29.6, p.front)] as [(CGFloat, CGFloat)] {
            let hip = x + (mid - x) * 0.6 * p.curl, leg = NSBezierPath()
            leg.move(to: NSPoint(x: hip, y: 5.6))
            leg.line(to: NSPoint(x: hip + swing, y: 1.9 + abs(swing) * 0.22 + 3.4 * p.curl))
            leg.lineWidth = 3.1; leg.lineCapStyle = .round; leg.stroke()
        }

        drawHead(p, ctx)

        // The shell sits in front: clear what is behind it, then fill it to the battery level.
        let body = shell(p), box = body.bounds
        ctx.compositingOperation = .destinationOut
        let gap = shell(p); gap.lineWidth = 2.6; gap.stroke(); gap.fill()
        ctx.compositingOperation = .sourceOver
        ctx.saveGraphicsState()
        body.addClip()
        NSColor.black.withAlphaComponent(0.32).set()
        NSRect(x: box.minX, y: 0, width: box.width * CGFloat(max(0, min(100, percent))) / 100, height: 22).fill(using: .sourceOver)
        NSColor.black.withAlphaComponent(0.75).set()   // armadillo bands, kept above the number
        for x in [-7.5, -2.5, 2.5, 7.5] as [CGFloat] {
            let band = NSBezierPath(), k = box.width / (right - left)
            band.move(to: NSPoint(x: mid + x * k, y: box.maxY + 1)); band.line(to: NSPoint(x: mid + x * 1.12 * k, y: box.maxY - 2.6))
            band.lineWidth = 0.9; band.lineCapStyle = .round; band.stroke()
        }
        ctx.restoreGraphicsState()
        NSColor.black.set()
        body.lineWidth = 1.3; body.stroke()

        if p.backpack {
            let pack = NSBezierPath(roundedRect: NSRect(x: 1.6, y: 8, width: 7.4, height: 8.6), xRadius: 2.4, yRadius: 2.4)
            ctx.compositingOperation = .destinationOut
            pack.lineWidth = 2; pack.stroke(); pack.fill()
            ctx.compositingOperation = .sourceOver
            pack.fill()
            NSBezierPath(roundedRect: NSRect(x: 3.2, y: 15.6, width: 4.2, height: 2.6), xRadius: 1.3, yRadius: 1.3).fill()   // bedroll
            ctx.compositingOperation = .destinationOut
            NSRect(x: 2.8, y: 11.8, width: 5, height: 1).fill(using: .destinationOut)
            ctx.compositingOperation = .sourceOver
        }
        drawNumber(percent, p.curl > 0.4 ? .none : mark, center: NSPoint(x: mid, y: 3.7 + box.height * 0.45))
    }

    private static func drawHead(_ p: Pose, _ ctx: NSGraphicsContext) {
        ctx.saveGraphicsState(); defer { ctx.restoreGraphicsState() }
        let t = NSAffineTransform()   // turn about the neck; pull in behind the shell when curling
        t.translateX(by: 36.6 - 22 * p.curl, yBy: 9.4); t.rotate(byDegrees: p.head); t.translateX(by: -37.8, yBy: -9.4)
        t.concat()

        for (x, lean) in [(38.9, -0.5), (41.6, 0.9)] as [(CGFloat, CGFloat)] {
            let ear = NSBezierPath(), top = 12 + 6.2 * p.ears, l = p.ears < 0.8 ? lean - 2 : lean
            ear.move(to: NSPoint(x: x - 1.1, y: 12))
            ear.curve(to: NSPoint(x: x + l, y: top), controlPoint1: NSPoint(x: x - 2, y: 12 + 3 * p.ears), controlPoint2: NSPoint(x: x + l - 1, y: top - 0.6))
            ear.curve(to: NSPoint(x: x + 1.3, y: 11.6), controlPoint1: NSPoint(x: x + l + 1.2, y: top - 0.8), controlPoint2: NSPoint(x: x + 2, y: 12 + 2.6 * p.ears))
            ear.close(); ear.fill()
        }
        let head = NSBezierPath()
        head.move(to: NSPoint(x: 37, y: 13.4))
        head.curve(to: NSPoint(x: 43.6, y: 10.2), controlPoint1: NSPoint(x: 39.6, y: 14.6), controlPoint2: NSPoint(x: 42.2, y: 13))
        head.curve(to: NSPoint(x: 49.6, y: 3.6), controlPoint1: NSPoint(x: 45, y: 7.4), controlPoint2: NSPoint(x: 47.4, y: 5))
        head.curve(to: NSPoint(x: 48.4, y: 1.9), controlPoint1: NSPoint(x: 50.6, y: 2.8), controlPoint2: NSPoint(x: 49.8, y: 1.6))
        head.curve(to: NSPoint(x: 37, y: 5.4), controlPoint1: NSPoint(x: 44.6, y: 2.4), controlPoint2: NSPoint(x: 39.6, y: 3.4))
        head.close(); head.fill()

        if p.tongue > 0 {   // out of the mouth under the snout and straight down, paler and set apart so it is no leg or second nose
            let tongue = NSBezierPath(), turn = p.head * .pi / 180, long = 1 + 3.2 * p.tongue, lip = NSPoint(x: 46.3, y: 1.9)
            let tip = NSPoint(x: lip.x - long * sin(turn), y: lip.y - long * cos(turn))
            tongue.move(to: NSPoint(x: 45.5, y: 2.9)); tongue.curve(to: tip, controlPoint1: NSPoint(x: 46.2, y: 2.6), controlPoint2: NSPoint(x: lip.x + 0.4, y: lip.y + 0.4))
            tongue.lineCapStyle = .round
            ctx.compositingOperation = .destinationOut
            tongue.lineWidth = 3.4; tongue.stroke()
            ctx.compositingOperation = .sourceOver
            NSColor.black.withAlphaComponent(0.6).set(); tongue.lineWidth = 1.9; tongue.stroke(); NSColor.black.set()
        }
        ctx.compositingOperation = .destinationOut
        if p.asleep { NSBezierPath(roundedRect: NSRect(x: 41, y: 8.6, width: 2.6, height: 0.9), xRadius: 0.4, yRadius: 0.4).fill() }
        else { NSBezierPath(ovalIn: NSRect(x: 41.6, y: 8, width: 1.9, height: 1.9)).fill() }
        ctx.compositingOperation = .sourceOver
        ctx.restoreGraphicsState(); ctx.saveGraphicsState()   // the rest stays upright

        for (at, size) in [(NSPoint(x: 43.8, y: 9.6), 6.5), (NSPoint(x: 47, y: 12.4), 8.5)].prefix(p.zs) as ArraySlice<(NSPoint, CGFloat)> {
            NSAttributedString(string: "z", attributes: [.font: NSFont.systemFont(ofSize: size, weight: .heavy), .foregroundColor: NSColor.black]).draw(at: at)
        }
    }

    private static func drawNumber(_ percent: Int, _ mark: Mark, center: NSPoint) {
        let text = NSAttributedString(string: "\(percent)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: percent >= 100 && mark != .none ? 9.5 : 11, weight: .bold), .foregroundColor: NSColor.black, .kern: -0.3])
        let name = switch mark { case .none: ""; case .charging: "bolt.fill"; case .holding: "pause.fill"; case .hot: "thermometer.medium" }
        let symbol = name.isEmpty ? nil : NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 7, weight: .bold))
        let t = text.size(), s = symbol?.size ?? .zero, space: CGFloat = symbol == nil ? 0 : 0.8
        var x = center.x - (t.width + s.width + space) / 2
        if let symbol { symbol.draw(in: NSRect(x: x, y: center.y - s.height / 2, width: s.width, height: s.height)); x += s.width + space }
        text.draw(at: NSPoint(x: x, y: center.y - t.height / 2))
    }
}
