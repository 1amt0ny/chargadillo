// SPDX-License-Identifier: GPL-2.0-only
import SwiftUI

// Where the power goes, as the life of an armadillo. The armadillo is the Mac and its belly is the battery, as in the icon and
// the menu bar. Power comes in at the charger as glowing grubs, which it eats. What the Mac uses is what it burns, and that
// leaves as embers. The difference fills the belly or comes out of it. A grub and an ember stand for the same watts and move
// at the same pace, so more of them mean more power. An idle Mac is an armadillo curled up in its burrow. The harder the Mac
// works, the more it is up to (Activity.swift): it comes out to sniff, then to dig, then to run, faster with more watts.
struct PowerFlow: View {
    let battery: Battery, activity: Activity
    var hot = false
    var shot: Date?   // one moment, for pictures
    @StateObject private var ui: PowerFlowState
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme
    @Environment(\.moment) private var moment

    static let size = CGSize(width: 288, height: 158)

    init(battery: Battery, activity: Activity, hot: Bool = false, shot: Date? = nil, state: PowerFlowState? = nil) {
        self.battery = battery; self.activity = activity; self.hot = hot; self.shot = shot
        _ui = StateObject(wrappedValue: state ?? PowerFlowState())
    }

    var body: some View {
        let burrow = Burrow(battery: battery, hot: hot), night = scheme == .dark
        let moved = max(battery.intoBattery, battery.fromBattery), side = battery.intoBattery >= Battery.trickle ? "Into battery" : battery.fromBattery >= Battery.trickle ? "From battery" : "Battery"
        let belly = moved >= Battery.trickle ? watts(moved) : "At rest", shot = shot ?? moment
        ZStack(alignment: .topLeading) {
            TimelineView(.animation(minimumInterval: ui.quick ? 1 / 30 : 1 / 20, paused: still || !ui.visible || shot != nil)) { time in
                let m = ui.moment(activity, watts: battery.powerUse, at: shot ?? time.date, still: still && shot == nil)
                ZStack(alignment: .topLeading) {
                    Backdrop(place: m.place, night: night, plugged: battery.adapter, eaten: battery.fromCharger).equatable()   // only drawn again when something in it changes
                    Canvas { g, _ in burrow.life(&g, m, night: night) }
                    label(side, belly, .leading)
                        .foregroundStyle(.white).offset(x: 216 - 110 * m.place.lift, y: 111 + 13 * m.place.lift)   // above ground it takes the empty den
                }
            }
            HStack {
                label("From charger", battery.adapter ? watts(battery.fromCharger) : "Unplugged", .leading)
                Spacer()
                label("Mac uses", watts(battery.powerUse), .trailing)
            }.foregroundStyle(night ? .white : Color(hex: 0x1d2b45)).padding(.leading, 62).padding(.trailing, 62).padding(.top, 8)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.18)))
        .background { if shot == nil { WindowWatcher { ui.visible = $0 } } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Power flow").accessibilityValue(spoken)
    }

    private func watts(_ w: Double) -> String { String(format: "%.1f W", w) }
    private func label(_ name: String, _ value: String, _ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 0) {
            Text(name).font(.system(size: 10, weight: .medium)).opacity(0.8)
            Text(value).font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit()
        }.fixedSize()
    }
    private var spoken: String {
        let b = battery
        var parts = [b.adapter ? "\(watts(b.fromCharger)) from the charger" : "Unplugged", "the Mac uses \(watts(b.powerUse))"]
        if b.intoBattery >= Battery.trickle { parts.append("\(watts(b.intoBattery)) into the battery") }
        if b.fromBattery >= Battery.trickle { parts.append("\(watts(b.fromBattery)) from the battery") }
        return parts.joined(separator: ", ")
    }
}

// Where the picture looks, and how far the armadillo has run.
private struct Place: Equatable {
    var lift: CGFloat = 0      // 0 in the burrow, 1 above ground
    var slide: CGFloat? = 0    // how far the burrow has moved aside; nothing once it is out of sight
    var road: CGFloat = 0
}

// One moment of its life: where it is, how much of each activity is in its moves, and where the moving things are.
private struct Moment {
    var place = Place(), rest = 0.0, sniff = 0.0, dig = 0.0, run = 0.0
    var ball: Double?          // on its way through the tunnel, rolled up: 0 in the den, 1 above ground
    var t = 0.0, gait = 0.0, walk = 0.0
    var stop: Double?          // seconds since it hit the brakes
    var lean = 0.0             // how it takes the stop: -1 leans back on its heels, above 0 it tips forward

    static let climb = 1.9, change = 0.6, world = 290.0, brake = 1.05, settle = 0.85
    static func skidded(_ s: Double) -> Double { let u = min(max(s / brake, 0), 1); return -world * (1 - u) * (1 - u) }   // where the burrow is while it brakes
    // It digs in bursts, as armadillos do: a good two seconds flat out, then a moment to look up.
    static func burst(_ t: Double) -> Double { let c = t.truncatingRemainder(dividingBy: 2.9); return smooth(min(1, max(0, c / 0.12))) * (1 - smooth(min(1, max(0, (c - 2.25) / 0.14)))) }
    static func pace(_ watts: Double) -> Double { 60 + min(watts, 110) }   // points a second along the ground
    private static func smooth(_ u: Double) -> Double { u * u * (3 - 2 * u) }
    private mutating func add(_ a: Activity, _ k: Double) { switch a { case .rest: rest += k; case .sniff: sniff += k; case .dig: dig += k; case .run: run += k } }

    // From one activity to the next: it stops running, goes through the tunnel, starts running, whichever apply, in that order.
    init(from: Activity, to: Activity, seconds: Double, watts: Double) {
        let start = min(2 * Moment.world / Moment.pace(watts), 3.4)   // until the burrow is out of sight, at an even acceleration
        var s = max(seconds, 0)
        if from != to {
            place.lift = 1
            if from == .run {
                if s < Moment.brake + Moment.settle {   // a full stop: heels in, a long skid, then it rocks back onto its feet
                    let k = Moment.smooth(min(1, s / 0.14)), after = s - Moment.brake
                    stop = s; place.slide = Moment.skidded(s); add(.run, 1 - k); add(.sniff, k)
                    lean = after < 0 ? -k : -cos(after * 2 * .pi / 0.46) * exp(-3.4 * after) * (1 - Moment.smooth(after / Moment.settle))
                    return
                }
                s -= Moment.brake + Moment.settle
            }
            if from.outside != to.outside {
                if s < Moment.climb { let u = to.outside ? s / Moment.climb : 1 - s / Moment.climb; place.lift = Moment.smooth(u); ball = u; add(u < 0.5 ? .rest : .sniff, 1); return }
                s -= Moment.climb
            }
            if to == .run {
                if s < start { let u = s / start; place.slide = Moment.world * u * u; add(.run, Moment.smooth(min(1, u * 1.6))); add(from.outside ? from : .sniff, 1 - Moment.smooth(min(1, u * 1.6))); return }
            } else if from.outside && to.outside && !(from == .run && to == .sniff) && s < Moment.change {
                let u = Moment.smooth(s / Moment.change); add(from == .run ? .sniff : from, 1 - u); add(to, u); return
            }
        }
        place = Place(lift: to.outside ? 1 : 0, slide: to == .run ? nil : 0); add(to, 1)
    }
}

@MainActor final class PowerFlowState: ObservableObject {
    @Published var visible = false
    @Published private(set) var quick = false   // more frames for its fastest moves
    private var clock = Travel(travelled: 3.2), steps = Travel(travelled: 0), march = Travel(travelled: 55), road = Travel(travelled: 0)
    private var from = Activity.rest, to: Activity?, since = Date.distantPast, slid: CGFloat? = 0, extra: CGFloat = 0

    fileprivate func moment(_ activity: Activity, watts: Double, at now: Date, still: Bool) -> Moment {
        if activity != to { from = to ?? activity; to = activity; since = now }
        var m = Moment(from: from, to: activity, seconds: still ? .infinity : now.timeIntervalSince(since), watts: watts)
        m.t = clock.phase(at: now, speed: 1)
        m.gait = steps.phase(at: now, speed: 3 * (m.rest + m.sniff) + m.dig * (2 + (21 + 0.1 * min(watts, 60)) * Moment.burst(m.t)) + m.run * (8 + 0.075 * min(watts, 110)))   // more watts, quicker legs
        m.walk = march.phase(at: now, speed: 17 + 23 * m.run)
        if let s = m.place.slide, let slid { extra += s - slid }
        slid = m.place.slide
        let hurry = m.dig > 0 || m.stop != nil
        if hurry != quick { DispatchQueue.main.async { self.quick = hurry } }
        m.place.road = extra + CGFloat(road.phase(at: now, speed: slid == nil ? Moment.pace(watts) : 0))
        return m
    }
}

extension Battery {
    static let trickle = 0.3   // below this, nothing worth showing goes into or out of the battery
    var intoBattery: Double { adapter ? max(0, batteryWatts) : 0 }
    var fromBattery: Double { adapter ? max(0, -batteryWatts) : powerUse }
    // Worked out from the other two, so the picture always adds up. What the charger really delivers is a few percent more,
    // because some of it is lost on the way.
    var fromCharger: Double { adapter ? max(0, powerUse + batteryWatts) : 0 }
}

// A line through the middle of a tunnel, with places and directions along it.
private struct Trail {
    var points: [CGPoint] = [], lengths: [CGFloat] = []
    var length: CGFloat { lengths.last ?? 0 }

    mutating func line(to p: CGPoint) {
        guard let from = points.last else { points = [p]; lengths = [0]; return }
        let long = hypot(p.x - from.x, p.y - from.y), n = max(1, Int(long / 3))
        for i in 1...n {
            let k = CGFloat(i) / CGFloat(n)
            points.append(CGPoint(x: from.x + (p.x - from.x) * k, y: from.y + (p.y - from.y) * k))
            lengths.append(length + long / CGFloat(n))
        }
    }
    // A quarter turn: angles in degrees, 0 is to the right and 90 is down.
    mutating func turn(around c: CGPoint, radius: CGFloat, from: Double, to: Double) {
        for i in 0...8 {
            let a = (from + (to - from) * Double(i) / 8) * .pi / 180
            line(to: CGPoint(x: c.x + radius * cos(a), y: c.y + radius * sin(a)))
        }
    }
    func at(_ s: CGFloat) -> (point: CGPoint, angle: Double) {
        var i = 1
        while i < points.count - 1 && lengths[i] < s { i += 1 }
        let a = points[i - 1], b = points[i], span = lengths[i] - lengths[i - 1], k = span > 0 ? (s - lengths[i - 1]) / span : 0
        return (CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k), atan2(b.y - a.y, b.x - a.x))
    }
    var path: Path { var p = Path(); p.addLines(points); return p }
}

private struct Backdrop: View, Equatable {
    let place: Place, night: Bool, plugged: Bool, eaten: Double
    var body: some View { Canvas { g, _ in Burrow.scenery(&g, place, night: night, plugged: plugged, eaten: eaten) } }
}

private struct Burrow {
    private let percent: Int, low: Bool, eaten: Double, burned: Double, feasts: Bool, drains: Bool, hot: Bool
    private var eats: Bool { eaten >= 1 }

    // Places as seen from the burrow. Above ground everything is "rise" lower.
    private static let ground: CGFloat = 46, rise: CGFloat = 60, bend: CGFloat = 20, floor: CGFloat = 148.5
    private static let plugX: CGFloat = 40, mealY: CGFloat = 113, doorX: CGFloat = 247, doorY: CGFloat = 82, doorWidth: CGFloat = 30
    private static let den = CGRect(x: 70, y: 63, width: 138, height: 88), curl = CGPoint(x: 141, y: 113.5)
    private static let ink = Color(hex: 0x1c1c28), skin = Color(hex: 0xf2b88f), dark = Color(hex: 0x2b1a12)
    private typealias S = Burrow

    private static func width(_ w: Double) -> CGFloat { w < Battery.trickle ? 7 : 10 + 17 * pow(min(1, w / 100), 0.8) }
    private static func mix(_ a: CGFloat, _ b: CGFloat, _ k: Double) -> CGFloat { a + (b - a) * CGFloat(k) }

    private static func trail(_ points: [(CGFloat, CGFloat)]) -> Trail { var t = Trail(); for (x, y) in points { t.line(to: CGPoint(x: x, y: y)) }; return t }
    private static let meal: Trail = {   // from the plug into the den
        var t = trail([(plugX, ground - 4)])
        t.turn(around: CGPoint(x: plugX + bend, y: mealY - bend), radius: bend, from: 180, to: 90)
        t.line(to: CGPoint(x: den.minX + 6, y: mealY)); t.line(to: CGPoint(x: 97, y: 121)); return t
    }()
    // The last stretch goes down in front of its nose and in below it, where the mouth is: when it stands, and when it lies curled up.
    private static func plate(_ way: [(CGFloat, CGFloat)]) -> Trail {
        var t = trail([(plugX, ground - 4)])
        t.turn(around: CGPoint(x: plugX + bend, y: mealY - bend), radius: bend, from: 180, to: 90)
        for (x, y) in way { t.line(to: CGPoint(x: x, y: y)) }
        return t
    }
    private static let stood = plate([(68, 113), (74, 115), (79, 121), (82, 129), (86, 136), (92, 140), (99, 141)]), lay = plate([(68, 113), (74, 116), (78, 123), (80, 132), (83, 140), (88, 145), (99, 146.5)])
    private static let door: Trail = {   // from its back to the way out
        var t = trail([(172, 97), (192, doorY + 4), (206, doorY)])
        t.turn(around: CGPoint(x: doorX - bend, y: doorY - bend), radius: bend, from: 90, to: 0)
        t.line(to: CGPoint(x: doorX, y: 4)); return t
    }()
    private static let roll: Trail = {   // the way it rolls: out of the den, up, and a hop to the left
        var t = trail([(curl.x, curl.y), (176, 100), (200, doorY + 2), (212, doorY)])
        t.turn(around: CGPoint(x: doorX - bend, y: doorY - bend), radius: bend, from: 90, to: 0)
        t.line(to: CGPoint(x: doorX, y: 27)); t.turn(around: CGPoint(x: doorX - 20, y: 27), radius: 20, from: 0, to: -90); t.line(to: CGPoint(x: 176, y: 19)); return t
    }()
    // Above ground, from the edge of the plug's mound, or from the plug that it runs after.
    private static let picnic = trail([(57, 103), (136, 103)]), chase = trail([(49, 93), (60, 101), (100, 101), (127, 95)])
    private static let smoke = trail([(186, 60), (212, 55), (232, 46), (243, 32), (249, -8)]), wake = trail([(196, 66), (232, 58), (262, 47), (296, 28)])

    init(battery b: Battery, hot: Bool) {
        percent = min(max(b.percent, 0), 100); low = b.percent <= 15; eaten = b.fromCharger; burned = b.powerUse; self.hot = hot
        feasts = b.intoBattery >= Battery.trickle; drains = b.fromBattery >= Battery.trickle
    }

    // MARK: What stands still

    static func scenery(_ g: inout GraphicsContext, _ place: Place, night: Bool, plugged: Bool, eaten: Double) {
        let w = PowerFlow.size.width, h = PowerFlow.size.height, top = ground + rise * place.lift, road = place.road
        func along(_ x: CGFloat, _ part: CGFloat = 1) -> CGFloat { let v = (x + road * part).truncatingRemainder(dividingBy: 320); return (v < 0 ? v + 320 : v) - 16 }   // things on the ground come round again
        let sky = night ? [Color(hex: 0x101736), Color(hex: 0x34437a)] : [Color(hex: 0x86cdf7), Color(hex: 0xdcf2ff)]
        g.fill(Path(CGRect(x: 0, y: 0, width: w, height: top + 6)), with: .linearGradient(Gradient(colors: sky), startPoint: .zero, endPoint: CGPoint(x: 0, y: top)))
        if night {
            for (x, y, r) in [(14.0, 12.0, 0.8), (31, 21, 0.6), (47, 9, 0.7), (142, 13, 0.9), (150, 31, 0.6), (92, 5, 0.6), (228, 7, 0.7), (7, 29, 0.6),
                              (22, 52, 0.7), (52, 44, 0.9), (78, 61, 0.6), (112, 47, 0.8), (161, 44, 0.6), (262, 52, 0.8), (280, 38, 0.6), (206, 55, 0.6), (38, 72, 0.6)] where y < top - 6 { g.fill(S.oval(x, y, 2 * r, 2 * r), with: .color(.white.opacity(0.8))) }
            var moon = g; moon.clip(to: S.oval(272, 13, 15, 15))
            moon.fill(S.oval(272, 13, 15, 15), with: .color(Color(hex: 0xfff3c4))); moon.fill(S.oval(277, 10, 13.5, 13.5), with: .color(Color(hex: 0x182148)))
        } else {
            g.fill(S.oval(272, 13, 24, 24), with: .color(Color(hex: 0xfff2a8).opacity(0.6))); g.fill(S.oval(272, 13, 15, 15), with: .color(Color(hex: 0xffd84d)))
        }
        if place.lift > 0 {   // hills and cacti far away
            let far = Color(hex: night ? 0x26335f : 0xb5dcc9), near = Color(hex: night ? 0x1c2a4f : 0x8fc7a4)
            var hills = Path(); hills.move(to: CGPoint(x: 0, y: top + 6))
            for x in stride(from: 0.0, through: w, by: 6) { let k = (x - road * 0.12) * 2 * .pi / 320; hills.addLine(to: CGPoint(x: x, y: top - (15 + 7 * sin(k) + 4 * sin(3 * k + 1)) * place.lift)) }
            hills.addLine(to: CGPoint(x: w, y: top + 6)); hills.closeSubpath(); g.fill(hills, with: .color(far))
            for (x, s) in [(20.0, 1.0), (118, 0.7), (190, 0.85), (283, 1.1)] {
                let q = CGPoint(x: along(x, 0.35), y: top + 2), k = s * place.lift; var c = Path()
                c.move(to: q); c.addLine(to: CGPoint(x: q.x, y: q.y - 30 * k))
                c.move(to: CGPoint(x: q.x, y: q.y - 12 * k)); c.addLine(to: CGPoint(x: q.x - 7 * k, y: q.y - 12 * k)); c.addLine(to: CGPoint(x: q.x - 7 * k, y: q.y - 21 * k))
                c.move(to: CGPoint(x: q.x, y: q.y - 9 * k)); c.addLine(to: CGPoint(x: q.x + 7 * k, y: q.y - 9 * k)); c.addLine(to: CGPoint(x: q.x + 7 * k, y: q.y - 17 * k))
                g.stroke(c, with: .color(near), style: StrokeStyle(lineWidth: 4.5 * k, lineCap: .round, lineJoin: .round))
            }
        }

        // The ground, cut open.
        var e = g; e.translateBy(x: 0, y: rise * place.lift)
        var turf = Path(), earth: Path
        turf.move(to: CGPoint(x: -4, y: ground))
        for x in stride(from: 0.0, through: w + 4, by: 4) { let k = (x - road) * 2 * .pi / 320; turf.addLine(to: CGPoint(x: x, y: ground + 1.2 * sin(3 * k) + 0.6 * sin(9 * k))) }
        earth = turf; earth.addLine(to: CGPoint(x: w + 4, y: h)); earth.addLine(to: CGPoint(x: -4, y: h)); earth.closeSubpath()
        let soil = night ? [Color(hex: 0x7a5236), Color(hex: 0x4a2f20)] : [Color(hex: 0xa87448), Color(hex: 0x70482e)]
        e.fill(earth, with: .linearGradient(Gradient(colors: soil), startPoint: CGPoint(x: 0, y: ground), endPoint: CGPoint(x: 0, y: h)))
        for (y, depth) in [(64.0, 3.0), (96, 4), (130, 3)] {   // layers
            var layer = Path()
            for x in stride(from: 0.0, through: w, by: 6) { let q = CGPoint(x: x, y: y + depth * sin((x - road) * 4 * .pi / 320 + y)); if x == 0 { layer.move(to: q) } else { layer.addLine(to: q) } }
            e.stroke(layer, with: .color(.black.opacity(0.10)), lineWidth: 5)
        }
        for (x, y, s) in [(14.0, 84.0, 6.0), (30, 120, 8), (20, 142, 5), (276, 88, 6), (228, 150, 6), (272, 148, 4), (92, 93, 4), (190, 95, 5), (150, 60, 5), (60, 58, 4)] { e.fill(S.oval(along(x + 16), y, s, s * 0.72), with: .color(.white.opacity(0.13))) }

        let grass = night ? Color(hex: 0x3f8a4c) : Color(hex: 0x4fb455)
        var o = e
        if let slide = place.slide {   // the burrow: first all rims, then all holes
            o.translateBy(x: slide, y: 0)
            var bone = Path(); bone.move(to: CGPoint(x: 26, y: 103)); bone.addLine(to: CGPoint(x: 38, y: 97))
            o.stroke(bone, with: .color(Color(hex: 0xf3e6d0).opacity(0.55)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
            for (x, y) in [(25.0, 101.4), (26.6, 104.6), (37.4, 95.4), (39, 98.6)] { o.fill(S.oval(x, y, 3.6, 3.6), with: .color(Color(hex: 0xf3e6d0).opacity(0.55))) }
            let den = Path(roundedRect: S.den, cornerRadius: 34, style: .continuous), rim = Color(hex: night ? 0x3a2418 : 0x573722)
            var shaft = Path(); shaft.addLines(S.door.points.filter { $0.x > S.den.maxX - 12 && $0.y > ground - 2 })
            S.mound(&o, at: doorX, half: 38, soil: soil[0])
            for (grow, color) in [(4.0, rim), (0.0, S.dark)] {
                o.stroke(S.meal.path, with: .color(color), style: StrokeStyle(lineWidth: S.mix(S.width(eaten), 7, place.lift) + 1 + grow, lineJoin: .round))
                o.stroke(shaft, with: .color(color), style: StrokeStyle(lineWidth: doorWidth + grow, lineJoin: .round))
                o.stroke(den, with: .color(color), lineWidth: grow); o.fill(den, with: .color(color))
            }
        }
        e.stroke(turf, with: .color(grass), lineWidth: 3)
        for i in 0..<14 {   // tufts, far enough apart that they are seen to go by
            let k = Double(i), x = along(k * 320 / 14 + 5 * sin(k * 2.3))
            for (dx, tall) in [(-3.2, 3.6), (0.0, 5.6), (3.4, 4.2)] {
                var blade = Path(); blade.move(to: CGPoint(x: x + dx * 0.5, y: ground + 1.5)); blade.addLine(to: CGPoint(x: x + dx + sin(k), y: ground - tall - sin(k * 1.7)))
                e.stroke(blade, with: .color(grass), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            }
        }
        if place.slide != nil {
            S.mound(&o, at: plugX, half: 24, soil: soil[0]); S.plug(&o, plugged: plugged)
            let rim = Color(hex: night ? 0x3a2418 : 0x573722)
            for (grow, color) in [(2.0, rim), (0.0, S.dark)] { o.fill(Path(roundedRect: CGRect(x: doorX - doorWidth / 2 - grow, y: ground - 7 - grow, width: doorWidth + 2 * grow, height: 24), cornerRadius: 9, style: .continuous), with: .color(color)) }   // the way in, in front of the grass
        }
    }

    private static func mound(_ g: inout GraphicsContext, at x: CGFloat, half: CGFloat, soil: Color) {
        var m = Path(); let k = half * 0.54
        m.move(to: CGPoint(x: x - half, y: ground + 3)); m.addCurve(to: CGPoint(x: x, y: ground - 12), control1: CGPoint(x: x - k, y: ground + 1), control2: CGPoint(x: x - k, y: ground - 12))
        m.addCurve(to: CGPoint(x: x + half, y: ground + 3), control1: CGPoint(x: x + k, y: ground - 12), control2: CGPoint(x: x + k, y: ground + 1)); m.closeSubpath()
        g.fill(m, with: .color(soil)); g.stroke(m, with: .color(.black.opacity(0.18)), lineWidth: 1)
    }

    // The charger's plug: stuck into the mound, or lying next to it.
    private static func plug(_ g: inout GraphicsContext, plugged: Bool) {
        var cable = Path()
        if plugged {
            cable.move(to: CGPoint(x: -4, y: ground - 7)); cable.addCurve(to: CGPoint(x: plugX, y: ground - 17), control1: CGPoint(x: 14, y: ground - 2), control2: CGPoint(x: 24, y: ground - 22))
            plug(&g, cable, at: CGPoint(x: plugX, y: ground - 12), turned: 180)
        } else {
            cable.move(to: CGPoint(x: -4, y: ground - 7)); cable.addCurve(to: CGPoint(x: 13, y: ground - 5), control1: CGPoint(x: 2, y: ground), control2: CGPoint(x: 6, y: ground - 3))
            plug(&g, cable, at: CGPoint(x: 16, y: ground - 5), turned: 78)
        }
    }
    private static func plug(_ g: inout GraphicsContext, _ cable: Path, at q: CGPoint, turned: Double) {
        var p = g; p.translateBy(x: q.x, y: q.y); p.rotate(by: .degrees(turned))
        g.stroke(cable, with: .color(ink), style: StrokeStyle(lineWidth: 4, lineCap: .round)); g.stroke(cable, with: .color(Color(hex: 0xe8ebf5)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        for x in [-3.2, 3.2] { p.fill(Path(roundedRect: CGRect(x: x - 1.1, y: -10, width: 2.2, height: 7), cornerRadius: 1), with: .color(ink)) }
        let body = Path(roundedRect: CGRect(x: -6.5, y: -5, width: 13, height: 10), cornerRadius: 3)
        p.fill(body, with: .color(.white)); p.stroke(body, with: .color(ink), lineWidth: 1.8)
    }

    // MARK: What moves

    @MainActor func life(_ g: inout GraphicsContext, _ m: Moment, night: Bool) {
        let lift = m.place.lift, home = max(0, 1 - 2 * lift), out = max(0, 2 * lift - 1), top = S.ground + S.rise * lift
        var b = g; b.translateBy(x: 0, y: S.rise * lift); b.opacity = home
        var u = g; u.opacity = out
        // Grubs on their way to its mouth.
        if home > 0 {
            var below = b; below.clip(to: Path(CGRect(x: 0, y: S.ground, width: PowerFlow.size.width, height: PowerFlow.size.height)))
            let way = curls ? S.lay : S.stood
            march(way, eaten, m.walk) { at, angle, along, lane, _ in
                let off = lane * min(1, (way.length - along) / 34)   // they line up for the mouth
                S.grub(&below, at: CGPoint(x: at.x - off * sin(angle), y: at.y + off * cos(angle)), angle: angle, squeeze: sin(m.t * 7 + along * 0.09), low: false)
            }
        }
        if out > 0 {
            if m.run < 1 { afoot(&u, m, top, night) }
            if m.run > 0 { rush(&u, m, top, night) }
            if let s = m.stop { skid(&u, s, top, night) }
            let way = m.run > 0.5 ? S.chase : S.picnic
            march(way, eaten, m.walk) { at, angle, along, lane, lanes in
                let up = (lane / 7.4 + CGFloat(lanes - 1) / 2) * 5.6 * min(1, (way.length - along) / 26)   // a crowd, piled up
                var q = u; q.opacity = out * min(1, along / 7) * abs(2 * m.run - 1)
                S.grub(&q, at: CGPoint(x: at.x, y: at.y - up), angle: angle, squeeze: sin(m.t * (7 + 6 * m.run) + along * 0.09), low: false)
            }
        }

        if let way = m.ball {   // rolled up in the tunnel, stretching at either end
            let k = min(max((way - 0.08) / 0.8, 0), 1), s = S.roll.length * k * k * (3 - 2 * k), q = S.roll.at(s).point
            let size = k < 0.25 ? S.mix(35, 15.5, k * 4) : k > 0.6 ? S.mix(15.5, 27, (k - 0.6) / 0.4) : 15.5
            if way > 0.92 { var c = g; body(&c, at: CGPoint(x: 222, y: top + 1), scale: 1, m, grown: 0.62 + 0.38 * (way - 0.92) / 0.08) }
            else if way < 0.08 && !curls { body(&b, at: CGPoint(x: 206, y: S.floor), scale: 1.13, m, grown: 1 - 0.38 * way / 0.08) }
            else { var c = g; c.translateBy(x: 0, y: S.rise * lift); ball(&c, at: q, radius: size, rolled: s / 17, head: 0, m) }
        } else if m.place.lift > 0 { body(&g, at: CGPoint(x: 222, y: top + 1), scale: 1, m) }
        else if curls { curled(&g, m) }
        else { body(&g, at: CGPoint(x: 206, y: S.floor), scale: 1.13, m) }

        // What it burns.
        if home > 0 {
            march(S.door, burned, m.walk) { at, angle, along, lane, _ in
                let first = min(1, along / 30), off = lane * first + 1.2 * sin(m.t * 3 + along * 0.13), sky = min(max((S.ground - at.y) / 36, 0), 1)
                S.ember(&b, at: CGPoint(x: at.x - off * sin(angle) + sky * 5 * sin(m.t * 1.7 + along * 0.1), y: at.y + off * cos(angle)), size: 1 + 0.18 * sin(m.t * 9 + along), glow: first * (1 - sky))
            }
        }
        if out > 0 && m.ball == nil {
            let way = m.run > 0.5 ? S.wake : S.smoke
            march(way, burned, m.walk) { at, angle, along, lane, _ in
                let first = min(1, along / 16), off = lane * (0.5 + 0.5 * first) + 1.6 * sin(m.t * 3 + along * 0.13), last = min(1, (way.length - along) / 34)
                S.ember(&u, at: CGPoint(x: at.x - off * sin(angle), y: at.y + off * cos(angle)), size: 1 + 0.18 * sin(m.t * 9 + along), glow: first * last * abs(2 * m.run - 1))
            }
        }
    }

    // One line for each lane, spaced by the watts.
    private func march(_ trail: Trail, _ watts: Double, _ walked: Double, _ draw: (CGPoint, Double, Double, CGFloat, Int) -> Void) {
        guard watts >= Battery.trickle else { return }
        let lanes = max(1, Int((S.width(watts) - 2) / 7.4)), gap = max(CGFloat(lanes) * 400 / watts, 11.5)
        for lane in 0..<lanes {
            var s = (CGFloat(walked) + CGFloat(lane) * gap * 0.41).truncatingRemainder(dividingBy: gap)
            while s < trail.length {
                let (p, a) = trail.at(s)
                draw(p, a, s, (CGFloat(lane) - CGFloat(lanes - 1) / 2) * 7.4, lanes)
                s += gap
            }
        }
    }

    // The hole it digs, the soil that flies, and what it smells.
    private func afoot(_ g: inout GraphicsContext, _ m: Moment, _ top: CGFloat, _ night: Bool) {
        let soil = Color(hex: night ? 0x8a5f40 : 0xb98253)
        if m.dig > 0 {
            var d = g; d.opacity *= m.dig
            let shake = Moment.burst(m.t) * 1.2 * sin(m.gait * 1.3)
            var pit = Path(); pit.move(to: CGPoint(x: 116, y: top - 1)); pit.addCurve(to: CGPoint(x: 182, y: top - 1), control1: CGPoint(x: 128, y: top + 22), control2: CGPoint(x: 168, y: top + 22)); pit.closeSubpath()
            d.fill(pit, with: .color(Color(hex: night ? 0x3a2418 : 0x573722)))
            var heap = Path(); heap.move(to: CGPoint(x: 188, y: top + 2)); heap.addQuadCurve(to: CGPoint(x: 229, y: top + 2), control: CGPoint(x: 209 + shake, y: top - 24)); heap.closeSubpath(); d.fill(heap, with: .color(soil))
            func clod(_ n: Int, of all: Int, life: Double, _ place: (Double, Double, Double) -> CGPoint, size: Double) {   // only what a burst threw up is in the air
                let k = Double(n), v = (m.t / life + k / Double(all)).truncatingRemainder(dividingBy: 1), one = (k * 0.618).truncatingRemainder(dividingBy: 1), two = (k * 0.381 + 0.2).truncatingRemainder(dividingBy: 1)
                guard Moment.burst(m.t - v * life) > 0.5 else { return }
                let q = place(v, one, two), s = size * (0.6 + 0.8 * two)
                d.fill(S.oval(q.x, q.y, s, s * 0.85), with: .color(soil))
            }
            for i in 0..<26 { clod(i, of: 26, life: 0.62, { v, one, two in CGPoint(x: 188 + (22 + 74 * one) * v, y: top - 6 - 4 * (26 + 34 * two) * v * (1 - v)) }, size: 5.4) }   // a fountain over its tail
            for i in 0..<8 { clod(i, of: 8, life: 0.4, { v, one, two in CGPoint(x: 136 - (12 + 24 * one) * v, y: top - 2 - 4 * (8 + 16 * two) * v * (1 - v)) }, size: 3.4) }        // and some past its nose
            for i in 0..<5 {   // dust
                let v = (m.t / 0.8 + Double(i) / 5).truncatingRemainder(dividingBy: 1), size = 8 + 18 * v
                if Moment.burst(m.t - v * 0.8) > 0.5 { d.fill(S.oval(196 + 34 * v, top - 6 - 16 * v, size, size * 0.75), with: .color(Color(hex: night ? 0xb08a68 : 0xd9b088).opacity(0.38 * (1 - v)))) }
            }
        }
        if m.sniff > 0 && m.stop == nil {   // drawn in through its nose
            for i in 0..<3 {
                let v = (m.t * 0.9 + Double(i) / 3).truncatingRemainder(dividingBy: 1), x = 122 - 15 * (1 - v)
                var puff = Path(); puff.addArc(center: CGPoint(x: x + 9, y: top - 6), radius: 5 + 5 * (1 - v), startAngle: .degrees(150), endAngle: .degrees(205), clockwise: false)
                g.stroke(puff, with: .color((night ? Color.white : Color(hex: 0x1d2b45)).opacity(0.75 * m.sniff * sin(v * .pi) * (eats ? 0.5 : 1))), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            }
        }
    }

    // Braking: its heels plough the ground, soil sprays ahead, and the dust it raised goes by.
    private func skid(_ g: inout GraphicsContext, _ s: Double, _ top: CGFloat, _ night: Bool) {
        let dust = Color(hex: night ? 0xb08a68 : 0xd9b088), soil = Color(hex: night ? 0x8a5f40 : 0xb98253), gone = 1 - min(1, max(0, (s - Moment.brake) / Moment.settle))
        let ploughed = Moment.skidded(s) - Moment.skidded(0)
        for (x, deep) in [(150.0, 5.0), (184, 3.5)] {
            var mark = Path(); mark.move(to: CGPoint(x: x, y: top + 1)); mark.addLine(to: CGPoint(x: min(x + ploughed, 300), y: top + 1))
            g.stroke(mark, with: .color(Color(hex: night ? 0x3a2418 : 0x573722).opacity(gone)), style: StrokeStyle(lineWidth: deep, lineCap: .round))
        }
        for i in 0..<20 {
            let k = Double(i), born = k * 0.05, age = (s - born) / 0.85, side = (k * 0.618).truncatingRemainder(dividingBy: 1)
            guard age > 0, age < 1 else { continue }
            let x = 146 + 40 * side - 34 * sqrt(age) + 0.45 * (Moment.skidded(s) - Moment.skidded(born)), size = 8 + 24 * sqrt(age)
            g.fill(S.oval(x, top - 4 - (8 + 16 * side) * age, size, size * 0.8), with: .color(dust.opacity(0.75 * (1 - age))))
        }
        for i in 0..<16 {
            let k = Double(i), born = k * 0.055, v = (s - born) / 0.5, one = (k * 0.618).truncatingRemainder(dividingBy: 1), size = 3 + 3 * one
            guard v > 0, v < 1 else { continue }
            g.fill(S.oval(142 - (26 + 50 * one) * v, top - 2 - 4 * (10 + 18 * (k * 0.27).truncatingRemainder(dividingBy: 1)) * v * (1 - v), size, size * 0.85), with: .color(soil))
        }
    }

    // Running: the charger flies ahead of its nose, dust stays behind.
    private func rush(_ g: inout GraphicsContext, _ m: Moment, _ top: CGFloat, _ night: Bool) {
        for i in 0..<6 {
            let k = Double(i), v = (m.gait * 0.13 + k / 6).truncatingRemainder(dividingBy: 1), size = 4 + 9 * v
            g.fill(S.oval(200 + 74 * v, top - 2 - (4 + 5 * k.truncatingRemainder(dividingBy: 3)) * v, size, size * 0.8), with: .color(Color(hex: night ? 0xb08a68 : 0xd9b088).opacity(0.55 * (1 - v) * m.run)))
        }
        for i in 0..<4 {   // the air
            let k = Double(i), v = (m.gait * 0.11 + k * 0.37).truncatingRemainder(dividingBy: 1), x = 70 + 230 * v, y = top - [58.0, 34, 50, 20][i]
            var streak = Path(); streak.move(to: CGPoint(x: x, y: y)); streak.addLine(to: CGPoint(x: x + 20, y: y))
            g.stroke(streak, with: .color(.white.opacity((night ? 0.28 : 0.7) * sin(v * .pi) * m.run)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
        }
        if eaten >= Battery.trickle {
            let q = CGPoint(x: 38 - 70 * (1 - m.run), y: top - 17 + 2.5 * sin(m.gait * 0.5)); var cable = Path()
            cable.move(to: CGPoint(x: q.x - 46, y: q.y + 4 * sin(m.gait * 0.5 + 1.8))); cable.addCurve(to: CGPoint(x: q.x - 5, y: q.y), control1: CGPoint(x: q.x - 30, y: q.y - 9), control2: CGPoint(x: q.x - 22, y: q.y + 8))
            S.plug(&g, cable, at: q, turned: 96 + 6 * sin(m.gait * 0.5))
        }
    }

    // A bit of burned energy.
    private static func ember(_ g: inout GraphicsContext, at p: CGPoint, size: Double, glow: Double) {
        g.fill(oval(p.x, p.y, 10 * size, 10 * size), with: .color(Color(hex: 0xff7a1a).opacity(0.30 * glow)))
        g.fill(oval(p.x, p.y, 6 * size, 6 * size), with: .color(Color(hex: 0xff8a2b).opacity(glow))); g.fill(oval(p.x, p.y, 3 * size, 3 * size), with: .color(Color(hex: 0xffe08a).opacity(glow)))
    }

    // A plump grub, 10 points long, crawling to the right before it is turned.
    private static func grub(_ g: inout GraphicsContext, at p: CGPoint, angle: Double, squeeze: Double, low: Bool, flip: Bool = false) {
        var c = g; c.translateBy(x: p.x, y: p.y); c.rotate(by: .radians(angle))
        if abs(angle) > .pi / 2 + 0.01 { c.scaleBy(x: 1, y: -1) }   // stays on its feet
        if flip { c.scaleBy(x: -1, y: 1) }
        let reach = 2.9 - 0.5 * squeeze, hump = 0.7 + 0.7 * squeeze
        var body = Path()
        body.addEllipse(in: CGRect(x: -reach - 2.4, y: -2.1, width: 4.8, height: 4.8)); body.addEllipse(in: CGRect(x: -2.7, y: -2.4 - hump, width: 5.4, height: 5.2)); body.addEllipse(in: CGRect(x: reach - 2.6, y: -2.5, width: 5.3, height: 5.3))
        c.stroke(body, with: .color(low ? Color(hex: 0x8f1d10) : Color(hex: 0x0b7a40)), lineWidth: 1.3)
        c.fill(body, with: .color(low ? Color(hex: 0xff7a55) : Color(hex: 0x7df07a)))
        c.fill(oval(-0.4, -1.5 - hump, 2.4, 1.2), with: .color(.white.opacity(0.75)))
        c.fill(oval(reach + 0.8, -0.6, 1.5, 1.8), with: .color(ink))
    }

    private static func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path { Path(ellipseIn: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)) }
    private func line(_ w: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round) }

    // MARK: The armadillo

    // The belly is the battery: see-through, with juice up to the present charge. While the Mac lives off it, embers rise in it.
    private func juice(_ b: inout GraphicsContext, _ box: CGRect, lively: Double, _ t: Double, tilt: Double = 0) {
        let level = box.maxY - box.height * Double(percent) / 100
        func surface(_ y: Double, _ height: Double, _ length: Double, _ speed: Double) -> Path {
            var p = Path(); p.move(to: CGPoint(x: box.minX - 5, y: box.maxY + 6))
            for x in stride(from: box.minX - 5, through: box.maxX + 5, by: 3) { p.addLine(to: CGPoint(x: x, y: y + height * sin(x / length * 2 * .pi + t * speed) - tilt * (x - box.midX))) }
            p.addLine(to: CGPoint(x: box.maxX + 5, y: box.maxY + 6)); p.closeSubpath(); return p
        }
        b.fill(surface(percent >= 100 ? box.minY - 4 : level, 1.1 * lively, 34, 2.2), with: .linearGradient(Gradient(colors: low ? [Color(hex: 0xffa27a), Color(hex: 0xf0442e)] : [Color(hex: 0x9dfb8c), Color(hex: 0x27c768)]), startPoint: CGPoint(x: 0, y: level), endPoint: CGPoint(x: 0, y: box.maxY + 2)))
        b.fill(surface(level + 6 + 0.12 * (box.maxY - level), 1.5 * lively, 27, -1.6), with: .color(Color(hex: low ? 0xb3200f : 0x0e9a52).opacity(0.32)))
        for i in 0..<7 {
            let k = Double(i), u = (t * (0.16 + 0.03 * k.truncatingRemainder(dividingBy: 3)) + k * 0.618).truncatingRemainder(dividingBy: 1), r = 1 + 0.7 * (k * 0.75).truncatingRemainder(dividingBy: 1)
            let x = box.minX + 5 + (box.width - 10) * (k * 0.414 + 0.1).truncatingRemainder(dividingBy: 1) + sin(t + k)
            if drains && i < 5 { S.ember(&b, at: CGPoint(x: x, y: box.maxY - (box.height - 4) * u), size: 0.75, glow: min(1, 4 * u, 4 * (1 - u))) }
            else { let y = box.maxY - (box.maxY - level) * u; b.stroke(S.oval(x, y, 2 * r, 2 * r), with: .color(.white.opacity(0.7)), lineWidth: 0.8) }
        }
    }

    // The number as an outline, made once for each percentage: laying out text for every frame costs more than all the rest.
    @MainActor private static var outlines: [Int: Path] = [:]
    @MainActor private static func outline(_ percent: Int) -> Path {
        if let p = outlines[percent] { return p }
        let system = NSFont.systemFont(ofSize: 16, weight: .heavy), font = system.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 16) } ?? system
        let all = CGMutablePath()
        for run in CTLineGetGlyphRuns(CTLineCreateWithAttributedString(NSAttributedString(string: "\(percent)%", attributes: [.font: font]))) as! [CTRun] {
            let n = CTRunGetGlyphCount(run), used = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            var glyphs = [CGGlyph](repeating: 0, count: n), places = [CGPoint](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(), &glyphs); CTRunGetPositions(run, CFRange(), &places)
            for k in 0..<n { if let shape = CTFontCreatePathForGlyph(used, glyphs[k], nil) { all.addPath(shape, transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: places[k].x, ty: 0)) } }
        }
        let box = all.boundingBoxOfPath, p = Path(all).offsetBy(dx: -box.midX, dy: -box.midY)
        outlines[percent] = p
        return p
    }
    @MainActor private func number(_ g: inout GraphicsContext, size: CGFloat) {
        g.scaleBy(x: size / 16, y: size / 16)
        let p = S.outline(percent)
        g.stroke(p, with: .color(S.ink), style: line(3.4)); g.fill(p, with: .color(.white))
    }

    private var curls: Bool { !feasts && !hot }   // to fill its belly, or in the heat, it stays on its feet

    // At rest: in its den, breathing. With the charger in, its head looks out for the few grubs it needs.
    @MainActor private func curled(_ g: inout GraphicsContext, _ m: Moment) {
        let breath = sin(m.t * 1.5)
        g.fill(S.oval(S.curl.x, S.floor, 62, 5), with: .color(.black.opacity(0.35)))
        ball(&g, at: CGPoint(x: S.curl.x, y: S.curl.y - 0.4 * breath), radius: 35 + 0.4 * breath, rolled: 0, head: eats ? 1 : 0, m)
        if !eats {   // fast asleep
            for i in 0..<3 {
                let u = (m.t * 0.28 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                let x = 106 - 12 * u + 2.5 * sin(5 * u), y = 96 - 25 * u, half = 2 + 1.7 * u
                var z = Path(); z.addLines([CGPoint(x: x - half, y: y - half), CGPoint(x: x + half, y: y - half), CGPoint(x: x - half, y: y + half), CGPoint(x: x + half, y: y + half)])
                g.stroke(z, with: .color(.white.opacity(0.85 * min(1, 5 * u, 3 * (1 - u)))), style: line(1.6 + 0.6 * u))
            }
        }
    }

    // Rolled up. The bands turn as it rolls, the juice stays level. "head" is how far its head looks out.
    @MainActor private func ball(_ g: inout GraphicsContext, at q: CGPoint, radius: CGFloat, rolled: Double, head: Double, _ m: Moment) {
        let ink = GraphicsContext.Shading.color(S.ink), skin = GraphicsContext.Shading.color(S.skin), blush = Color(hex: 0xff8fa3)
        var c = g; c.translateBy(x: q.x, y: q.y); c.scaleBy(x: radius / 35, y: radius / 35)   // drawn 70 wide, about its middle
        let shell = S.oval(0, 0, 67, 67)
        c.fill(shell, with: .linearGradient(Gradient(colors: [Color(hex: 0x8d94ae), Color(hex: 0x666d88)]), startPoint: CGPoint(x: 0, y: -33), endPoint: CGPoint(x: 0, y: 33)))
        c.drawLayer { b in
            b.clip(to: shell)
            juice(&b, CGRect(x: -34, y: -32, width: 68, height: 64), lively: m.ball == nil ? 0.5 : 2, m.t)
            var r = b; r.rotate(by: .radians(rolled))
            for (a, bow) in [(-62.0, 10.0), (-28, 5), (4, 0), (36, -5), (68, -10)] {   // bands fan out from where its head and tail meet
                let k = (a - 25) * .pi / 180; var p = Path()
                p.move(to: CGPoint(x: -15, y: 15)); p.addQuadCurve(to: CGPoint(x: -15 + 62 * cos(k), y: 15 + 62 * sin(k)), control: CGPoint(x: -15 + 30 * cos(k) + bow, y: 15 + 30 * sin(k) - bow))
                r.stroke(p, with: .color(S.ink.opacity(0.5)), style: line(2))
            }
            var shine = Path(); shine.addArc(center: .zero, radius: 26, startAngle: .degrees(205), endAngle: .degrees(240), clockwise: false); b.stroke(shine, with: .color(.white.opacity(0.7)), style: line(3.6))
        }
        c.stroke(shell, with: ink, lineWidth: 4.2)
        if m.ball == nil || radius > 24 { var n = c; n.translateBy(x: m.ball != nil ? 0 : percent > 99 ? 12.5 : 11, y: -4); number(&n, size: percent > 99 ? 14 : 16) }

        // Its face, tucked in at the lower left: only the snout and an ear when asleep, all of it when it nibbles.
        guard m.ball == nil else { return }
        var h = c; h.translateBy(x: -19, y: 17); h.scaleBy(x: -0.86, y: 0.86)
        let chew = head > 0 ? abs(sin(m.t * 3)) : 0
        h.rotate(by: .degrees(head > 0 ? 12 + 3 * chew : 40 + 0.8 * sin(m.t * 1.5))); h.translateBy(x: head > 0 ? 3 : -3, y: 0)
        for (x, y, turn) in [(-7.0, -20.0, -30.0), (6, -21, 8)] {
            var e = h; e.translateBy(x: x, y: y + 9); e.rotate(by: .degrees(turn + 2 * sin(m.t * 1.1))); e.translateBy(x: 0, y: -9)
            e.fill(S.oval(0, 0, 11, 20), with: skin); e.stroke(S.oval(0, 0, 11, 20), with: ink, lineWidth: 3.4); e.fill(S.oval(0, 1, 4, 10), with: .color(blush))
        }
        var bite = h; bite.translateBy(x: -70, y: -38); mouth(&bite, open: 0.7 * chew, tongue: 0, hangs: false)   // the same head as when it stands
        var face = Path()
        face.move(to: CGPoint(x: -12, y: 0)); face.addCurve(to: CGPoint(x: 14, y: -10), control1: CGPoint(x: -12, y: -18), control2: CGPoint(x: 6, y: -21))
        face.addCurve(to: CGPoint(x: 31, y: 7), control1: CGPoint(x: 20, y: -2), control2: CGPoint(x: 26, y: 3)); face.addCurve(to: CGPoint(x: -12, y: 0), control1: CGPoint(x: 30, y: 16), control2: CGPoint(x: -12, y: 24)); face.closeSubpath()
        h.fill(face, with: skin); h.stroke(face, with: ink, style: line(3.8)); h.fill(S.oval(0, 8, 9, 6), with: .color(blush.opacity(0.7)))
        h.fill(S.oval(30, 6, 8, 7.5), with: .color(Color(hex: 0xff6b86))); h.stroke(S.oval(30, 6, 8, 7.5), with: ink, lineWidth: 2.8)
        for x in head > 0 ? [1.0, 13] : [-1, 10.5] {
            if head > 0 { sight(&h, x, -5, look: 2, lid: 6) }
            else { var shut = Path(); shut.move(to: CGPoint(x: x - 4, y: -3)); shut.addQuadCurve(to: CGPoint(x: x + 4, y: -3), control: CGPoint(x: x, y: 2.5)); h.stroke(shut, with: ink, style: line(2.4)) }
        }
    }

    // Its open mouth, drawn before the head, which covers the upper half. The jaw drops below the snout and the tongue comes out over
    // it: long and narrow, as an armadillo's is, and redder than the nose, so the two never look alike.
    private func mouth(_ h: inout GraphicsContext, open: Double, tongue: Double, hangs: Bool) {
        guard open > 0.1 else { return }
        let ink = GraphicsContext.Shading.color(S.ink)
        var j = h; j.translateBy(x: 74, y: 50.5); j.rotate(by: .degrees(-9 + 27 * open))   // turns about its hinge
        var jaw = Path()
        jaw.move(to: CGPoint(x: -4, y: -2)); jaw.addLine(to: CGPoint(x: 18, y: 0.5)); jaw.addQuadCurve(to: CGPoint(x: 17, y: 4.6), control: CGPoint(x: 22, y: 2.8)); jaw.addQuadCurve(to: CGPoint(x: -4, y: 3), control: CGPoint(x: 7, y: 7)); jaw.closeSubpath()
        j.fill(jaw, with: .color(S.skin)); j.stroke(jaw, with: ink, style: line(3.2))
        j.fill(Path { p in p.addLines([CGPoint(x: -2, y: 1), CGPoint(x: 18.5, y: 1.2), CGPoint(x: 21, y: -10), CGPoint(x: -2, y: -10)]) }, with: .color(Color(hex: 0x5e1a2b)))
        guard tongue > 0.05 else { return }
        // Over the lip, then down when it pants, or forward with the tip turned up when it licks up a grub.
        let near = 9 + 8 * min(1, 2.5 * tongue)   // still inside the mouth at first
        let lip = CGPoint(x: near, y: -1.4), tip = hangs ? CGPoint(x: 21.5 + tongue, y: 9.5 * tongue) : CGPoint(x: near + 12 * tongue, y: -1.4 + 2.6 * tongue), over = hangs ? CGPoint(x: 23, y: -1) : CGPoint(x: near + 7 * tongue, y: -1.4 + 5.5 * tongue)
        let middle = [CGPoint(x: 7, y: -0.6)] + (0...10).map { i in let u = Double(i) / 10, v = 1 - u; return CGPoint(x: v * v * lip.x + 2 * u * v * over.x + u * u * tip.x, y: v * v * lip.y + 2 * u * v * over.y + u * u * tip.y) }
        for (more, color) in [(3.0, S.ink), (0, Color(hex: 0xe2405c))] {
            for i in 1..<middle.count { var piece = Path(); piece.move(to: middle[i - 1]); piece.addLine(to: middle[i]); j.stroke(piece, with: .color(color), style: line((hangs ? 5.6 : 5 - 0.2 * Double(i)) + more)) }
        }
        var groove = Path(); groove.addLines(Array(middle.dropLast(hangs ? 3 : 4))); j.stroke(groove, with: .color(Color(hex: 0xa3203c)), style: line(1))
    }

    // One eye. "lid" is how far it is closed, out of 13.
    private func sight(_ h: inout GraphicsContext, _ x: CGFloat, _ y: CGFloat, look: CGFloat, lid: CGFloat) {
        let eye = S.oval(x, y, 12, 13), ink = GraphicsContext.Shading.color(S.ink)
        h.fill(eye, with: .color(.white)); h.fill(S.oval(x + 2, y + look, 5.5, 6), with: ink)
        if lid > 0 { h.drawLayer { l in l.clip(to: eye); l.fill(Path(CGRect(x: x - 7, y: y - 8, width: 14, height: lid + 1.5)), with: .color(S.skin)); var edge = Path(); edge.move(to: CGPoint(x: x - 7, y: y - 6.5 + lid)); edge.addLine(to: CGPoint(x: x + 7, y: y - 6.5 + lid)); l.stroke(edge, with: ink, lineWidth: 2) } }
        h.stroke(eye, with: ink, lineWidth: 2.8)
    }

    // On its feet, drawn on a grid of 100 by 62, looking right, then turned to face its meal. "q" is where its tail end touches the ground.
    @MainActor private func body(_ g: inout GraphicsContext, at q: CGPoint, scale: CGFloat, _ m: Moment, grown: CGFloat = 1) {
        let t = m.t, step = m.gait, digs = m.dig * Moment.burst(t), looks = m.dig - digs, back = max(0, -m.lean), over = max(0, m.lean), ink = GraphicsContext.Shading.color(S.ink), skin = GraphicsContext.Shading.color(S.skin), shade = GraphicsContext.Shading.color(Color(hex: 0xc98559))
        var c = g; c.translateBy(x: q.x, y: q.y - 62 * scale); c.scaleBy(x: -scale, y: scale)
        if grown < 1 { c.translateBy(x: 46, y: 62); c.scaleBy(x: grown, y: grown); c.translateBy(x: -46, y: -62) }
        c.fill(S.oval(44, 61.5, 74 - 10 * m.run * abs(sin(step)), 4), with: .color(.black.opacity(0.35)))
        let hop = m.rest * (hot ? 0.4 * sin(t * 9) : -0.8 * abs(sin(t * 5))) - m.run * (2.5 + 2.5 * sin(step + 0.8)) + digs * 1.8 * sin(step * 2)
        c.translateBy(x: m.sniff * 2.5 * sin(t * 0.7) * (1 - abs(m.lean)) + digs * (3 + 2.2 * sin(step)) + 5 * over, y: hop)
        c.translateBy(x: 32, y: 55); c.rotate(by: .degrees(digs * (13 + 3 * sin(step)) + looks * 1 + m.sniff * 3 * (1 - abs(m.lean)) + m.run * 4.5 * sin(step - 0.6))); c.translateBy(x: -32, y: -55)
        if m.lean != 0 { let foot = m.lean < 0 ? 24.0 : 60; c.translateBy(x: foot, y: 60); c.rotate(by: .degrees(m.lean * 16)); c.translateBy(x: -foot, y: -60) }

        var tail = Path(); let wag = sin(t * 5) * m.rest + sin(t * 1.9) * 1.4 * m.sniff + sin(step) * (1.8 * digs + 1.3 * m.run) - 3.5 * back + 3 * over
        tail.move(to: CGPoint(x: 15, y: 44)); tail.addCurve(to: CGPoint(x: 4 - 9 * m.run, y: 22 + 10 * m.run + 3 * wag), control1: CGPoint(x: 0, y: 44), control2: CGPoint(x: 11 - 9 * m.run, y: 31 + 9 * m.run))
        c.stroke(tail, with: ink, style: line(7.5)); c.stroke(tail, with: skin, style: line(3.8))
        for (x, front, far) in [(33.0, false, true), (62, true, true), (24, false, false), (54, true, false)] {
            let gallop = step + (front ? 0 : 2.3) + (far ? 0.6 : 0), scrape = step + (far ? .pi : 0), paw = front && !far ? max(0, sin(t * 1.3)) * m.sniff : 0
            let dx = m.run * 15 * sin(gallop) + (front ? digs * (12 + 13 * cos(scrape)) : -5 * digs) + 4 * paw + back * (front ? 15 : 12) + over * (front ? 4 : -6), dy = -m.run * 7 * max(0, cos(gallop)) + (front ? digs * (1 + 8 * sin(scrape)) : -3 * digs) - 4.5 * paw + back * (front ? 13 : -1)
            var leg = Path(); leg.move(to: CGPoint(x: x, y: 46)); leg.addLine(to: CGPoint(x: x + dx, y: 56 + dy))
            c.stroke(leg, with: ink, style: line(12)); c.stroke(leg, with: far ? shade : skin, style: line(7))
        }

        var shell = Path()
        shell.move(to: CGPoint(x: 11, y: 50)); shell.addCurve(to: CGPoint(x: 42, y: 9), control1: CGPoint(x: 8, y: 23), control2: CGPoint(x: 21, y: 9))
        shell.addCurve(to: CGPoint(x: 73, y: 50), control1: CGPoint(x: 63, y: 9), control2: CGPoint(x: 76, y: 23)); shell.addQuadCurve(to: CGPoint(x: 11, y: 50), control: CGPoint(x: 42, y: 55)); shell.closeSubpath()
        c.fill(shell, with: .linearGradient(Gradient(colors: [Color(hex: 0x8d94ae), Color(hex: 0x666d88)]), startPoint: CGPoint(x: 0, y: 9), endPoint: CGPoint(x: 0, y: 52)))
        c.drawLayer { b in
            b.clip(to: shell)
            juice(&b, CGRect(x: 11, y: 9, width: 62, height: 43.5), lively: 1 + 1.2 * m.run + 1.3 * m.dig * Moment.burst(t) + abs(m.lean), t, tilt: -0.34 * m.lean)
            if feasts {   // a meal lands in the belly
                for i in 0..<2 {
                    let u = (t * 0.55 + Double(i) / 2).truncatingRemainder(dividingBy: 1)
                    b.opacity = u > 0.75 ? (1 - u) * 4 : 1
                    S.grub(&b, at: CGPoint(x: 70 - 13 * u - 4 * Double(i), y: 24 + 26 * u * u), angle: 2.2, squeeze: 0, low: false)
                    b.opacity = 1
                }
            }
            for x in [23.0, 34, 50, 61] { var p = Path(); p.move(to: CGPoint(x: x - 2, y: 6)); p.addQuadCurve(to: CGPoint(x: x, y: 56), control: CGPoint(x: x + 5, y: 28)); b.stroke(p, with: .color(S.ink.opacity(0.55)), style: line(2)) }
            var shine = Path(); shine.move(to: CGPoint(x: 18, y: 28)); shine.addQuadCurve(to: CGPoint(x: 35, y: 14), control: CGPoint(x: 23, y: 17)); b.stroke(shine, with: .color(.white.opacity(0.7)), style: line(3.4))
        }
        c.stroke(shell, with: ink, style: line(4))
        var n = c; n.translateBy(x: 34.5, y: 34); n.scaleBy(x: -1, y: 1); number(&n, size: 15)   // turned back, so it can be read

        // The head turns about the neck: nose to the ground when it sniffs or digs, a little higher while grubs go in below it.
        let chew = eats ? abs(sin(t * 6)) : 0, twitch = sin(t * 17) * m.sniff
        var h = c; h.translateBy(x: 68, y: 38)
        h.rotate(by: .degrees(m.rest * (hot ? -12 : 3 * chew - 2) + m.sniff * ((eats ? 9 : 21) + (eats ? 3 : 5) * sin(t * 1.1) + 0.8 * twitch) * (1 - abs(m.lean)) + 4 * back + 12 * over + digs * (15 + 7 * sin(step + 1)) - looks * (9 + 3 * sin(t * 14)) + m.run * ((eats ? 2 : -7) - 3.5 * sin(step - 0.6)))); h.translateBy(x: -68, y: -38)
        for (x, y, turn) in [(64.0, 17.0, -12.0), (78, 17, 14)] {
            var e = h; e.translateBy(x: x, y: y + 9); e.rotate(by: .degrees(turn * (low ? 2.6 : 1) - 24 * m.run + 34 * back - 22 * over + 5 * sin(step) * (m.run + 1.8 * digs) + 2 * sin(t * 4) * (m.rest + 2 * m.sniff))); e.translateBy(x: 0, y: -9)
            e.fill(S.oval(0, 0, 11, 21), with: skin); e.stroke(S.oval(0, 0, 11, 21), with: ink, lineWidth: 3.4); e.fill(S.oval(0, 1, 4, 11), with: .color(Color(hex: 0xff8fa3)))
        }
        let pants = hot && !feasts
        if pants { mouth(&h, open: 0.75 + 0.25 * sin(t * 9), tongue: 0.8 + 0.2 * sin(t * 9 - 0.7), hangs: true) }
        else { mouth(&h, open: chew * (1 - 0.6 * digs), tongue: max(0, (chew - 0.35) / 0.65) * (1 - digs), hangs: false) }   // no licking with its nose in the dirt
        var head = Path()
        head.move(to: CGPoint(x: 58, y: 38)); head.addCurve(to: CGPoint(x: 84, y: 28), control1: CGPoint(x: 58, y: 20), control2: CGPoint(x: 76, y: 17))
        head.addCurve(to: CGPoint(x: 101, y: 45), control1: CGPoint(x: 90, y: 36), control2: CGPoint(x: 96, y: 41)); head.addCurve(to: CGPoint(x: 58, y: 38), control1: CGPoint(x: 100, y: 54), control2: CGPoint(x: 58, y: 62)); head.closeSubpath()
        h.fill(head, with: skin); h.stroke(head, with: ink, style: line(3.8)); h.fill(S.oval(69, 46, 9, 6), with: .color(Color(hex: 0xff8fa3).opacity(0.7)))
        if !eats && !pants { var smile = Path(); smile.move(to: CGPoint(x: 77, y: 47)); smile.addQuadCurve(to: CGPoint(x: 93, y: low ? 47 : 49), control: CGPoint(x: 85, y: low ? 46 : 53)); h.stroke(smile, with: ink, style: line(2.4)) }
        h.fill(S.oval(100, 44 + 0.9 * twitch, 8, 7.5), with: .color(Color(hex: 0xff6b86))); h.stroke(S.oval(100, 44 + 0.9 * twitch, 8, 7.5), with: ink, lineWidth: 2.8)
        for x in [71.0, 84] { sight(&h, x, 32, look: back > 0.2 ? 0 : eats ? 2 : 1.5 * (m.sniff + digs), lid: low ? 4.5 : 0) }
        if pants {   // drops of sweat
            for i in 0..<3 { let u = (t * 0.7 + Double(i) / 3).truncatingRemainder(dividingBy: 1); h.fill(S.oval(60 + 13 * Double(i) - 4 * u, 8 - 12 * sin(u * .pi) + 5 * u, 4, 5.5), with: .color(Color(hex: 0x8fdcff).opacity(1.2 - u))) }
        }
    }
}
