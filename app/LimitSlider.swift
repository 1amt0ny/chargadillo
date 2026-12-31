// SPDX-License-Identifier: GPL-2.0-only
import SwiftUI

// The charge limit slider: a battery on its side. The juice shows the charge now and the rolled-up
// armadillo marks the limit. Both use the battery's full 0 to 100% as their scale, so they compare at a glance.
struct LimitSlider: View {
    enum Flow { case charging, resting, draining }

    @Binding var limit: Double                  // whole numbers, 20 to 100
    let charge: Int, flow: Flow
    let limited: Bool                           // false while charging to full: nothing is off limits then
    let editing: (Bool) -> Void                 // like Slider's: true when a change begins, false when it is done
    @StateObject private var ui: LimitSliderState
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.moment) private var moment
    @Environment(\.isEnabled) private var enabled

    static let range = 20.0...100.0
    private static let size = CGSize(width: 288, height: 36), ball: CGFloat = 36
    private static let shell = CGRect(x: 0.75, y: 3.75, width: 280, height: 28.5), inside = shell.insetBy(dx: 3, dy: 3)
    static func x(_ percent: Double) -> CGFloat { inside.minX + inside.width * percent / 100 }
    static func roll(from: Double, to: Double) -> Double { (x(to) - x(from)) / (ball / 2) * 180 / .pi }   // degrees, without slipping

    init(limit: Binding<Double>, charge: Int, flow: Flow, limited: Bool, state: LimitSliderState? = nil, editing: @escaping (Bool) -> Void) {
        _limit = limit; self.charge = charge; self.flow = flow; self.limited = limited; self.editing = editing
        _ui = StateObject(wrappedValue: state ?? LimitSliderState())
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: still || !ui.visible || moment != nil)) { time in
                Canvas { g, _ in draw(&g, phase: ui.juice.phase(at: moment ?? time.date, speed: flow == .charging ? 2.6 : flow == .draining ? -1.1 : 0.7)) }
            }
            ArmadilloBall(awake: !ui.dragging)
                .frame(width: Self.ball, height: Self.ball)
                .rotationEffect(.degrees(ui.roll))
                .scaleEffect(ui.dragging ? 1.08 : 1)
                .saturation(enabled ? 1 : 0).opacity(enabled ? 1 : 0.6)
                .offset(x: Self.x(limit) - Self.ball / 2)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(WindowWatcher { ui.visible = $0; if !$0 { drop() } })
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged(drag).onEnded { _ in drop() })
        .pointerStyle(!enabled ? .default : ui.dragging ? .grabActive : .grabIdle)
        .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 11))
        .focusable(enabled, interactions: .activate)
        .onKeyPress(keys: [.leftArrow, .downArrow, .rightArrow, .upArrow, .home, .end], phases: [.down, .repeat], action: press)
        .accessibilityRepresentation {   // VoiceOver gets the standard slider
            Slider(value: Binding(get: { limit }, set: { limit = $0.rounded() }), in: Self.range, onEditingChanged: editing)
                .accessibilityLabel("Charge limit").accessibilityValue(limit >= 100 ? "No limit" : "\(Int(limit))%")
        }
    }

    // The binding can still give the old value when events come fast, so the change in progress is kept in "now".
    private func move(to value: Double) {
        let v = min(max(value.rounded(), Self.range.lowerBound), Self.range.upperBound)
        guard v != ui.now else { return }
        if ui.dragging && !still { ui.roll += Self.roll(from: ui.now, to: v) }
        ui.now = v; limit = v
    }

    // Grabbing the armadillo keeps it under the pointer where it was caught; a click elsewhere calls it over.
    private func drag(_ d: DragGesture.Value) {
        if !ui.dragging {
            let off = d.startLocation.x - Self.x(limit)
            ui.grab = abs(off) <= Self.ball / 2 ? off : 0
            ui.settle?.cancel(); ui.settle = nil
            ui.now = limit; ui.dragging = true; editing(true)
        }
        move(to: (d.location.x - ui.grab - Self.inside.minX) / Self.inside.width * 100)
    }

    private func drop() {
        guard ui.dragging else { return }
        withAnimation(still ? nil : .spring(duration: 0.55, bounce: 0.45)) { ui.dragging = false; ui.roll = (ui.roll / 360).rounded() * 360 }   // back on its feet
        editing(false)
    }

    // Arrows move 1 point, 10 with Option or Shift. A held key saves once, when it stops.
    private func press(_ k: KeyPress) -> KeyPress.Result {
        guard enabled, !ui.dragging else { return .ignored }
        let step = k.modifiers.isDisjoint(with: [.option, .shift]) ? 1.0 : 10
        if ui.settle == nil { ui.now = limit; editing(true) } else { ui.settle?.cancel() }
        switch k.key {
        case .leftArrow, .downArrow: move(to: ui.now - step)
        case .rightArrow, .upArrow: move(to: ui.now + step)
        case .home: move(to: Self.range.lowerBound)
        default: move(to: Self.range.upperBound)
        }
        let done = DispatchWorkItem { ui.settle = nil; editing(false) }
        ui.settle = done
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: done)
        return .handled
    }

    private func draw(_ g: inout GraphicsContext, phase: Double) {
        let box = Self.inside, level = Self.x(Double(min(max(charge, 0), 100))), stop = Self.x(limit), low = charge <= 15
        let shell = Path(roundedRect: Self.shell, cornerRadius: 9, style: .continuous)
        g.fill(shell, with: .color(.primary.opacity(0.07)))
        g.stroke(shell, with: .color(.primary.opacity(0.42)), lineWidth: 1.5)
        g.fill(Path(roundedRect: CGRect(x: 282.6, y: 12, width: 5, height: 12), cornerRadii: .init(topLeading: 1, bottomLeading: 1, bottomTrailing: 3, topTrailing: 3)), with: .color(.primary.opacity(0.42)))

        g.clip(to: Path(roundedRect: box, cornerRadius: 6.5, style: .continuous))
        g.drawLayer { j in
            // The front of the juice sloshes around the exact level.
            var juice = Path()
            juice.move(to: CGPoint(x: box.minX, y: box.minY))
            for y in stride(from: box.minY, through: box.maxY, by: 0.75) {
                let round = 3.5 * pow(abs(y - box.midY) / (box.height / 2), 5)
                let slosh = charge >= 100 ? 6 : 1.8 * sin(y * 0.19 + phase * 1.3) + 0.7 * sin(y * 0.31 - phase * 1.9) + 0.6 - round
                juice.addLine(to: CGPoint(x: max(box.minX, level + slosh), y: y))
            }
            juice.addLine(to: CGPoint(x: box.minX, y: box.maxY)); juice.closeSubpath()
            j.clip(to: juice)
            let colors: [Color] = low ? [Color(hex: 0xffa27a), Color(hex: 0xf0442e)] : [Color(hex: 0x9dfb8c), Color(hex: 0x27c768)]
            j.fill(Path(box), with: .linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: 0, y: box.minY), endPoint: CGPoint(x: 0, y: box.maxY)))

            // Two currents run through it, one behind the other.
            for (y, height, length, pace, color) in [(9.0, 2.6, 58.0, 1.0, Color(hex: low ? 0xb3200f : 0x0e9a52).opacity(0.38)), (15.0, 2.2, 41.0, 1.5, Color.white.opacity(0.28))] {
                var wave = Path()
                wave.move(to: CGPoint(x: box.minX, y: box.maxY))
                for x in stride(from: box.minX, through: box.maxX + 3, by: 3) { wave.addLine(to: CGPoint(x: x, y: box.minY + y + height * sin(x / length * 2 * .pi - phase * pace))) }
                wave.addLine(to: CGPoint(x: box.maxX + 3, y: box.maxY)); wave.closeSubpath()
                j.fill(wave, with: .color(color))
            }
            // Bubbles drift along with the current.
            for i in 0..<14 {
                let s = Double(i), across = (s * 0.618 + phase * (0.021 + 0.004 * (s * 0.37).truncatingRemainder(dividingBy: 1) * 4)).truncatingRemainder(dividingBy: 1)
                let at = box.minX + box.width * (across < 0 ? across + 1 : across), r = 1 + 1.3 * (s * 0.754).truncatingRemainder(dividingBy: 1)
                let y = box.minY + 5 + 13 * (s * 0.414).truncatingRemainder(dividingBy: 1) + 1.4 * sin(phase * 0.9 + s)
                j.stroke(Path(ellipseIn: CGRect(x: at - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(0.75)), lineWidth: 0.9)
            }
            j.fill(Path(roundedRect: CGRect(x: box.minX + 4, y: box.minY + 2.4, width: max(0, level - box.minX - 9), height: 2.6), cornerRadius: 1.3), with: .color(.white.opacity(0.6)))
        }
        // Past the limit the battery is roped off.
        if limited && limit < 100 {
            g.drawLayer { r in
                r.clip(to: Path(CGRect(x: stop, y: box.minY, width: box.maxX - stop, height: box.height)))
                if level > stop { r.fill(Path(box), with: .color(Color(nsColor: .windowBackgroundColor).opacity(0.45))) }
                var ropes = Path()
                for x in stride(from: box.maxX + box.height, through: stop - box.height, by: -7) { ropes.move(to: CGPoint(x: x, y: box.minY)); ropes.addLine(to: CGPoint(x: x - box.height, y: box.maxY)) }
                r.stroke(ropes, with: .color(.primary.opacity(0.2)), lineWidth: 1.5)
            }
        }
    }
}

@MainActor final class LimitSliderState: ObservableObject {
    @Published var dragging = false
    @Published var visible = false
    @Published var roll = 0.0   // degrees
    var now = 0.0, grab: CGFloat = 0, settle: DispatchWorkItem?
    var juice = Travel(travelled: 7)
}

// Adds up the way something has gone, so a change of speed or a closed panel never makes it jump.
struct Travel {
    var travelled: Double
    private var last: Date?
    init(travelled: Double) { self.travelled = travelled }
    mutating func phase(at now: Date, speed: Double) -> Double {
        if let last { travelled += min(max(now.timeIntervalSince(last), 0), 0.1) * speed }
        last = now
        return travelled
    }
}

// The app icon's armadillo, rolled up. Drawn on a 100 by 100 grid.
struct ArmadilloBall: View {
    let awake: Bool
    var body: some View { Canvas { g, size in Self.draw(&g, size: size, awake: awake) } }

    static func draw(_ g: inout GraphicsContext, size: CGSize, awake: Bool) {
        g.scaleBy(x: size.width / 100, y: size.height / 100)
        let ink = GraphicsContext.Shading.color(Color(hex: 0x1c1c28)), skin = GraphicsContext.Shading.color(Color(hex: 0xf2b88f))
        func line(_ width: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
        func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path { Path(ellipseIn: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)) }

        let ball = oval(50, 50, 86, 86)
        g.fill(oval(50, 50, 99, 99), with: .color(.white.opacity(0.9)))   // a light rim lifts it off the juice
        g.fill(ball, with: .linearGradient(Gradient(colors: [Color(hex: 0xf0b184), Color(hex: 0xb8714a)]), startPoint: CGPoint(x: 30, y: 8), endPoint: CGPoint(x: 60, y: 95)))
        var c = g; c.clip(to: ball)
        for (from, bend, to) in [((44, 60), (20, 66), (4, 84)), ((42, 52), (22, 48), (2, 54)), ((44, 44), (30, 28), (12, 20)), ((52, 38), (48, 20), (38, 2))] as [((CGFloat, CGFloat), (CGFloat, CGFloat), (CGFloat, CGFloat))] {
            var band = Path()
            band.move(to: CGPoint(x: from.0, y: from.1)); band.addQuadCurve(to: CGPoint(x: to.0, y: to.1), control: CGPoint(x: bend.0, y: bend.1))
            c.stroke(band, with: ink, style: line(4.5))
        }
        var shine = Path()
        shine.addArc(center: CGPoint(x: 50, y: 50), radius: 34, startAngle: .degrees(205), endAngle: .degrees(232), clockwise: false)
        c.stroke(shine, with: .color(.white.opacity(0.7)), style: line(6))
        g.stroke(ball, with: ink, lineWidth: 6)

        // The head pokes out, nose down.
        for (x, y, turn) in [(54.0, 27.0, -14.0), (71.0, 26.0, 16.0)] {
            var e = g; e.translateBy(x: x, y: y); e.rotate(by: .degrees(turn))
            e.fill(oval(0, 0, 14, 26), with: skin); e.stroke(oval(0, 0, 14, 26), with: ink, lineWidth: 4.5)
            e.fill(oval(0, 1, 5, 14), with: .color(Color(hex: 0xff8fa3)))
        }
        var head = Path()
        head.move(to: CGPoint(x: 44, y: 50))
        head.addCurve(to: CGPoint(x: 80, y: 42), control1: CGPoint(x: 46, y: 28), control2: CGPoint(x: 72, y: 26))
        head.addCurve(to: CGPoint(x: 90, y: 76), control1: CGPoint(x: 86, y: 54), control2: CGPoint(x: 97, y: 66))
        head.addCurve(to: CGPoint(x: 44, y: 50), control1: CGPoint(x: 76, y: 86), control2: CGPoint(x: 42, y: 82))
        head.closeSubpath()
        g.fill(head, with: skin); g.stroke(head, with: ink, style: line(5))
        g.fill(oval(56, 65, 11, 8), with: .color(Color(hex: 0xff8fa3).opacity(0.7)))
        g.fill(oval(89, 72, 12, 11), with: .color(Color(hex: 0xff6b86))); g.stroke(oval(89, 72, 12, 11), with: ink, lineWidth: 4)
        for x in [59.0, 75.0] {
            if awake {
                g.fill(oval(x, 49, 14, 16), with: .color(.white)); g.stroke(oval(x, 49, 14, 16), with: ink, lineWidth: 3.5)
                g.fill(oval(x + 1.5, 51, 6.5, 7.5), with: ink)
            } else {   // squeezed shut while it rolls
                var lid = Path()
                lid.move(to: CGPoint(x: x - 6, y: 52)); lid.addQuadCurve(to: CGPoint(x: x + 6, y: 52), control: CGPoint(x: x, y: 42))
                g.stroke(lid, with: ink, style: line(4.5))
            }
        }
    }
}

// One moment for everything that moves, for pictures. On screen there is none, and the clock counts.
private struct MomentKey: EnvironmentKey { static let defaultValue: Date? = nil }
extension EnvironmentValues { var moment: Date? { get { self[MomentKey.self] } set { self[MomentKey.self] = newValue } } }

// Tells whether the panel is on screen, so nothing moves while it is closed.
struct WindowWatcher: NSViewRepresentable {
    let changed: (Bool) -> Void

    final class Watcher: NSView {
        var changed: (Bool) -> Void = { _ in }
        private var seen: NSObjectProtocol?
        override func viewDidMoveToWindow() {
            seen.map(NotificationCenter.default.removeObserver); seen = nil
            if let window {
                seen = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.report() } }
            }
            DispatchQueue.main.async { [weak self] in self?.report() }
        }
        private func report() { changed(window?.occlusionState.contains(.visible) ?? false) }
    }
    func makeNSView(context: Context) -> Watcher { let v = Watcher(); v.changed = changed; return v }
    func updateNSView(_ v: Watcher, context: Context) { v.changed = changed }
}

extension Color {
    init(hex: Int) { self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
}
