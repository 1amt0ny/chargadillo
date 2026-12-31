// SPDX-License-Identifier: GPL-2.0-only
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// Development pictures: every frame of every action, and a looping overview.
enum Render {
    private static func bitmap(_ size: NSSize, scale: Int, _ draw: () -> Void) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        draw(); NSGraphicsContext.restoreGraphicsState()
        return rep
    }
    private static func tinted(_ i: NSImage, _ c: NSColor) -> NSImage {
        NSImage(size: i.size, flipped: false) { r in i.draw(in: r); c.set(); r.fill(using: .sourceAtop); return true }
    }
    private static let sample: [Action: Int] = [.low: 9, .tripFull: 100, .limit: 59, .napping: 59, .charging: 56, .trip: 84, .hot: 72]
    private static func label(_ s: String, _ at: NSPoint) { s.draw(at: at, withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor(white: 0.75, alpha: 1)]) }

    static func frames(to path: String) {
        let rows = Action.previews, w: CGFloat = 3300, h: CGFloat = 66
        let rep = bitmap(NSSize(width: w, height: h * CGFloat(rows.count)), scale: 1) {
            NSColor(white: 0.13, alpha: 1).set(); NSRect(x: 0, y: 0, width: w, height: 2000).fill()
            for (i, a) in rows.enumerated() {
                let y = h * CGFloat(rows.count - 1 - i)
                label(a.rawValue, NSPoint(x: 4, y: y + 50))
                var seen: [Pose] = [a.rest]; for f in a.frames() where !seen.contains(f.pose) { seen.append(f.pose) }
                for (n, p) in seen.enumerated() {
                    tinted(Armadillo.image(percent: sample[a] ?? 52, mark: a.mark ?? .none, pose: p), .white)
                        .draw(in: NSRect(x: 6 + CGFloat(n) * 114, y: y + 3, width: 104, height: 44))
                }
            }
        }
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    // The power flow picture as a loop: what the armadillo does at each level of power, on the charger and on its belly.
    @MainActor static func burrow(to path: String, dark: Bool) {
        func b(_ percent: Int, _ adapter: Bool, _ into: Double, _ use: Double) -> Battery { Battery(percent: percent, adapter: adapter, charging: into > 0, batteryWatts: into, systemWatts: use) }
        let cells: [(String, Battery)] = [
            ("Idle, at the limit: curled up, nibbles what it burns", b(70, true, 0, 7.6)), ("Idle, unplugged: asleep, lives off its belly", b(64, false, -6.2, 6.2)),
            ("Light work, charging: sniffs, belly fills", b(56, true, 48, 14.8)), ("Light work, unplugged: sniffs", b(48, false, -13.5, 13.5)),
            ("More work, charging: digs, belly fills", b(41, true, 60.5, 28.4)), ("More work, unplugged: digs", b(35, false, -26.1, 26.1)),
            ("Hard work, at the limit: runs, eats on the way", b(70, true, 0, 74)), ("Hard work, unplugged: runs", b(28, false, -61, 61))]
        let states = cells.map { _ in PowerFlowState() }
        movie(to: path, frames: 160, tick: 0.05) { now in
            LazyVGrid(columns: [GridItem(.fixed(288), spacing: 16), GridItem(.fixed(288))], alignment: .leading, spacing: 14) {
                ForEach(0..<cells.count, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(cells[i].0).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                        PowerFlow(battery: cells[i].1, activity: .next(after: nil, watts: cells[i].1.powerUse), shot: now, state: states[i])
                    }
                }
            }.padding(16).background(dark ? Color(white: 0.12) : Color(white: 0.95)).environment(\.colorScheme, dark ? .dark : .light)
        }
    }

    // A working day in half a minute: from one level to the next and back home.
    @MainActor static func day(to path: String, dark: Bool) {
        let state = PowerFlowState(), hours: [(Double, Double)] = [(0, 6.4), (3, 14.2), (8, 27.5), (12.5, 78), (20, 15.1), (25.5, 6.8), (30, 0)]
        let begin = Date(timeIntervalSinceReferenceDate: 0); var activity: Activity?
        movie(to: path, frames: 375) { now in
            let s = now.timeIntervalSince(begin), watts = hours.last { $0.0 <= s }!.1, plugged = s < 16.5
            activity = .next(after: activity, watts: watts)
            let into = plugged ? min(94 - watts, 52) * (s < 3 ? 0 : 1) : -watts
            return PowerFlow(battery: Battery(percent: Int(plugged ? 52 + s * 0.6 : 62 - (s - 16.5) * 0.4), adapter: plugged, charging: into > 0, batteryWatts: into, systemWatts: watts), activity: activity!, shot: now, state: state)
                .padding(12).background(dark ? Color(white: 0.12) : Color(white: 0.95)).environment(\.colorScheme, dark ? .dark : .light)
        }
    }

    // Its two wildest moves: digging, and stopping from a run.
    @MainActor static func moves(to path: String, dark: Bool) {
        let digger = PowerFlowState(), runner = PowerFlowState()
        movie(to: path, frames: 174, tick: 0.04) { now in   // two bursts of digging long, so it goes round without a jump there
            let s = now.timeIntervalSinceReferenceDate + 1, runs = s > 1 && s < 3.6, use = runs ? 74.0 : 14.6
            return VStack(alignment: .leading, spacing: 5) {
                Text("Digging").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                PowerFlow(battery: Battery(percent: 41, adapter: true, charging: true, batteryWatts: 60.5, systemWatts: 28.4), activity: .dig, shot: now, state: digger)
                Text("Stopping from a run").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).padding(.top, 9)
                PowerFlow(battery: Battery(percent: 62, adapter: false, batteryWatts: -use, systemWatts: use), activity: runs ? .run : .sniff, shot: now, state: runner)
            }.padding(14).background(dark ? Color(white: 0.12) : Color(white: 0.95)).environment(\.colorScheme, dark ? .dark : .light)
        }
    }

    @MainActor private static func movie<V: View>(to path: String, frames: Int, tick: Double = 0.08, _ picture: (Date) -> V) {
        _ = NSApplication.shared
        guard let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.gif.identifier as CFString, frames, nil) else { return }
        CGImageDestinationSetProperties(out, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for i in 0..<frames {
            autoreleasepool {
                let r = ImageRenderer(content: picture(Date(timeIntervalSinceReferenceDate: Double(i) * tick))); r.scale = 2
                if let cg = r.cgImage { CGImageDestinationAddImage(out, cg, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: tick]] as CFDictionary) }
            }
        }
        CGImageDestinationFinalize(out)
    }

    static func overview(to path: String) {
        let acts = Action.previews, cols = 3, cw: CGFloat = 190, ch: CGFloat = 92, rows = (acts.count + cols - 1) / cols, tick = 0.05, length = 14.0
        let lines = acts.map { a -> [Frame] in
            let once = a.frames() + [Frame(pose: a.rest, seconds: 0.6)], long = once.reduce(0) { $0 + $1.seconds }
            return Array(repeatElement(once, count: Int(length / long) + 1).joined())
        }
        let n = Int(length / tick)
        guard let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.gif.identifier as CFString, n, nil) else { return }
        CGImageDestinationSetProperties(out, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for i in 0..<n {
            let rep = bitmap(NSSize(width: cw * CGFloat(cols), height: ch * CGFloat(rows)), scale: 2) {
                NSColor(white: 0.13, alpha: 1).set(); NSRect(x: 0, y: 0, width: 2000, height: 2000).fill()
                for (k, a) in acts.enumerated() {
                    let x = CGFloat(k % cols) * cw, y = CGFloat(rows - 1 - k / cols) * ch
                    var t = Double(i) * tick, pose = a.rest
                    for f in lines[k] { pose = f.pose; if t < f.seconds { break }; t -= f.seconds }
                    label(a.rawValue, NSPoint(x: x + 14, y: y + 70))
                    tinted(Armadillo.image(percent: sample[a] ?? 52, mark: a.mark ?? .none, pose: pose), .white).draw(in: NSRect(x: x + 14, y: y + 8, width: 130, height: 55))
                }
            }
            if let cg = rep.cgImage { CGImageDestinationAddImage(out, cg, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: tick]] as CFDictionary) }
        }
        CGImageDestinationFinalize(out)
    }
}
