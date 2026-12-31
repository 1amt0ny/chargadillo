// SPDX-License-Identifier: GPL-2.0-only
import AppKit

struct Frame { var pose: Pose; var seconds: Double }

// What the armadillo does. States that last (charging, on battery, ...) have several moves, played in
// shuffled order with a short pause in between; the rest play once.
enum Action: String, CaseIterable, Identifiable {
    case plugged = "Plugged in", unplugged = "Unplugged", charging = "Charging", limit = "Limit reached", napping = "Holding at the limit"
    case battery = "On battery", low = "Battery low", hot = "Paused for heat", trip = "Charging for a trip", tripFull = "Full for the trip"
    case clicked = "Clicked", waiting = "Waiting", sniff = "Sniff"
    var id: String { rawValue }
    static let previews: [Action] = [.plugged, .unplugged, .charging, .limit, .napping, .battery, .low, .hot, .trip, .tripFull, .clicked]

    var rest: Pose {
        switch self {
        case .napping: Pose(sy: 0.96, head: -2, ears: 0.55, asleep: true, zs: 1)
        case .low: Pose(sx: 1.03, sy: 0.92, head: -3, ears: 0.5)
        case .hot: Pose(head: 20, tongue: 0.6)
        case .trip, .tripFull: Pose(head: 14, backpack: true)
        case .charging: Pose(head: 8)
        default: Pose()
        }
    }

    // Seconds of stillness between moves, picked at random so it never looks like clockwork.
    var pause: ClosedRange<Double> {
        switch self {
        case .charging: 0.8...2; case .trip: 0.6...1.4; case .hot: 0.6...1.4; case .tripFull: 1...2.5
        case .battery, .waiting: 1.2...3; case .napping: 1...2.5; case .low: 2.5...4.5; default: 2...4
        }
    }

    var mark: Armadillo.Mark? {   // for previews
        switch self { case .charging, .trip: .charging; case .limit, .napping: .holding; case .hot: .hot; default: Armadillo.Mark.none }
    }

    // Everything it does in this state, one move after the other: for previews and pictures.
    func frames() -> [Frame] { Array(moves().map { $0 + [Frame(pose: rest, seconds: 0.45)] }.joined()) }

    func moves() -> [[Frame]] {
        func f(_ s: Double, _ change: (inout Pose) -> Void = { _ in }) -> Frame { var p = rest; change(&p); return Frame(pose: p, seconds: s) }
        // Tail up and down, with the whole body wagging along.
        func wiggle(_ n: Int) -> [Frame] { (0..<n).flatMap { _ in [f(0.08) { $0.tail = 11; $0.x = 0.7; $0.ears = 1.15 }, f(0.08) { $0.tail = -0.8; $0.x = -0.7 }] } }
        func hop(_ n: Int) -> [Frame] {
            (0..<n).flatMap { _ in [f(0.08) { $0.sx = 1.07; $0.sy = 0.82; $0.ears = 0.8 }, f(0.09) { $0.y = 2.3; $0.ears = 1.2; $0.tail = 9; $0.back = -2.6; $0.front = 2.6; $0.head += 8 },
                                    f(0.09) { $0.y = 1.5; $0.tail = 5; $0.ears = 1.1; $0.head += 4 }, f(0.08) { $0.sx = 1.07; $0.sy = 0.82; $0.ears = 0.8 }] }
        }
        func run(_ strides: Int, _ s: Double) -> [Frame] {   // legs stretched out, then gathered
            (0..<strides).flatMap { _ in [f(s) { $0.back = -4.2; $0.front = 4.2; $0.y = 1.5; $0.tail = 8; $0.ears = 0.7 }, f(s) { $0.y = 0.6; $0.tail = 4 },
                                          f(s) { $0.back = 4.2; $0.front = -4.2; $0.sy = 0.92; $0.sx = 1.03; $0.tail = 1 }, f(s) { $0.y = 0.6; $0.tail = 5 }] }
        }
        // Quick nose bobs at the ground, then the snout goes up into the air for more.
        func sniffing(_ n: Int) -> [Frame] {
            (0..<n).flatMap { _ in
                (0..<3).flatMap { _ in [f(0.08) { $0.head = -6 }, f(0.08) { $0.head = 3; $0.ears = 1.1 }] } + [f(0.07) { $0.head = 14 }]
                    + (0..<3).flatMap { _ in [f(0.08) { $0.head = 28; $0.ears = 1.15; $0.tail = 3 }, f(0.08) { $0.head = 21; $0.ears = 0.95; $0.tail = 1 }] } + [f(0.07) { $0.head = 12 }]
            }
        }
        func look() -> [Frame] {   // pricks up its ears, looks about, blinks
            [f(0.07) { $0.head = 14; $0.ears = 1.1 }, f(0.35) { $0.head = 26; $0.ears = 1.2 }, f(0.1) { $0.head = 26; $0.ears = 1.2; $0.asleep = true }, f(0.25) { $0.head = 26; $0.ears = 1.2 },
             f(0.07) { $0.head = 26; $0.ears = 0.7 }, f(0.3) { $0.head = 26; $0.ears = 1.2 }, f(0.07) { $0.head = 12 }]
        }
        func scratch() -> [Frame] {   // hind leg going at its belly
            [f(0.1) { $0.sy = 0.95; $0.head = 18 }] + (0..<6).flatMap { _ in [f(0.06) { $0.back = 4.6; $0.sy = 0.95; $0.head = 20; $0.x = 0.4; $0.ears = 0.8 }, f(0.06) { $0.back = 1.5; $0.sy = 0.95; $0.head = 16; $0.x = -0.3 }] }
        }
        func shake(_ n: Int) -> [Frame] { (0..<n).flatMap { _ in [f(0.06) { $0.x = 1.3; $0.ears = 0.6; $0.tail = 6 }, f(0.06) { $0.x = -1.3; $0.ears = 1.1; $0.tail = 0 }] } }
        switch self {
        case .plugged: return [hop(3) + wiggle(6)]
        case .unplugged:
            let air: (inout Pose) -> Void = { $0.y = 2.3; $0.ears = 1.2; $0.head = 30; $0.tail = 12; $0.back = -4; $0.front = 4 }
            return [[f(0.08) { $0.sy = 0.8; $0.sx = 1.08 }, f(0.34, air), f(0.09) { $0.sx = 1.09; $0.sy = 0.78 }] + shake(5) + run(3, 0.06) + look()]
        case .charging: return [run(6, 0.065), run(3, 0.08) + hop(2) + run(3, 0.06), run(4, 0.07) + wiggle(4), hop(3)]
        case .trip: return [run(9, 0.05), run(4, 0.06) + hop(2) + run(5, 0.05), hop(2) + run(6, 0.05)]
        case .limit:
            return [hop(2) + wiggle(7) + [f(0.12) { $0.head = 16; $0.tongue = 0.5 }, f(0.5) { $0.head = 26; $0.tongue = 1; $0.sx = 1.05; $0.asleep = true; $0.ears = 0.7 },   // a big yawn
                                          f(0.3) { $0.head = 2; $0.ears = 0.7 }, f(0.5) { $0.ears = 0.55; $0.asleep = true; $0.head = -2 }]]
        case .napping:
            let snore = [f(0.25) { $0.sx = 1.03; $0.sy = 1 }, f(0.5) { $0.sx = 1.06; $0.sy = 1.05; $0.head = 3; $0.zs = 2 }, f(0.25) { $0.sx = 1.03; $0.sy = 1; $0.zs = 2 }, f(0.4) { $0.sy = 0.93; $0.zs = 0 }]
            // Asleep, but running in its dream.
            let dream = (0..<6).flatMap { _ in [f(0.08) { $0.back = -2.6; $0.front = 2.6; $0.tail = 3; $0.zs = 2 }, f(0.08) { $0.back = 2.6; $0.front = -2.6; $0.ears = 0.75; $0.zs = 2 }] }
            let twitch = (0..<3).flatMap { _ in [f(0.08) { $0.ears = 1; $0.tail = 5 }, f(0.1) { $0.head = 2 }] }
            return [snore + snore, snore + dream, twitch + snore]
        case .battery: return [sniffing(2), run(3, 0.08) + sniffing(1), look() + wiggle(4), scratch(), hop(2), shake(4) + look()]
        case .low:   // tired, but it keeps trying
            let sag = [f(0.4) { $0.sx = 1.07; $0.sy = 0.8; $0.head = -5 }]
            let shiver = (0..<5).flatMap { _ in [f(0.06) { $0.x = 0.8 }, f(0.06) { $0.x = -0.8 }] }
            let lift = [f(0.15) { $0.head = 6; $0.ears = 0.7 }, f(0.45) { $0.head = 16; $0.ears = 0.9 }, f(0.1) { $0.head = 4; $0.ears = 0.6 }] + sag
            let stagger = (0..<3).flatMap { _ in [f(0.16) { $0.back = -2; $0.front = 2; $0.x = 0.6 }, f(0.16) { $0.back = 2; $0.front = -2; $0.x = -0.6; $0.sy = 0.88 }] }
            return [sag + shiver, lift, stagger + sag]
        case .hot:
            let pant = (0..<7).flatMap { _ in [f(0.1) { $0.tongue = 1; $0.sx = 1.05; $0.head = 23 }, f(0.1) { $0.tongue = 0.35; $0.sy = 0.94; $0.head = 17 }] }
            let fan = (0..<6).flatMap { _ in [f(0.08) { $0.ears = 1.25; $0.tongue = 1 }, f(0.08) { $0.ears = 0.6; $0.tongue = 0.8 }] }
            let hotFeet = (0..<4).flatMap { _ in [f(0.09) { $0.front = 3.6; $0.x = -0.5; $0.y = 0.6; $0.tongue = 1 }, f(0.09) { $0.back = -3.6; $0.x = 0.5; $0.y = 0.6; $0.tongue = 0.5 }] }
            return [pant, fan + pant, hotFeet + pant]
        case .tripFull: return [hop(3), wiggle(6) + look(), run(3, 0.06) + hop(1)]
        case .clicked:
            let roll = [0.9, -0.9, 0.9, -0.9].map { x in f(0.09) { $0.curl = 1; $0.x = x; $0.y = 0.5 } }
            return [[f(0.05) { $0.curl = 0.4 }, f(0.05) { $0.curl = 0.8 }, f(0.15) { $0.curl = 1 }] + roll + [f(0.06) { $0.curl = 0.5 }] + hop(1) + wiggle(3)]
        case .waiting: return [sniffing(1), look(), scratch(), wiggle(4)]
        case .sniff: return [(0..<3).flatMap { _ in [f(0.17) { $0.head = -6 }, f(0.17)] }]   // all that Calm does
        }
    }
}

// Plays actions and publishes one pose at a time. Only the menu bar label watches it, so the
// panel is not redrawn with every frame.
@MainActor final class Animator: ObservableObject {
    @Published private(set) var pose = Pose()
    @Published private(set) var previewMark: Armadillo.Mark?
    private var loop = Action.waiting, lively = true, hidden = Set<String>()
    private var task: Task<Void, Never>?

    init() {
        func watch(_ c: NotificationCenter, _ n: Notification.Name, _ why: String, _ off: Bool) {
            c.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.setHidden(why, off) } }
        }
        let w = NSWorkspace.shared.notificationCenter, d = DistributedNotificationCenter.default()
        watch(w, NSWorkspace.screensDidSleepNotification, "screen", true); watch(w, NSWorkspace.screensDidWakeNotification, "screen", false)
        watch(w, NSWorkspace.sessionDidResignActiveNotification, "session", true); watch(w, NSWorkspace.sessionDidBecomeActiveNotification, "session", false)
        watch(d, .init("com.apple.screenIsLocked"), "lock", true); watch(d, .init("com.apple.screenIsUnlocked"), "lock", false)
        w.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.restart() } }
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.restart() } }
    }

    private func setHidden(_ why: String, _ off: Bool) { if off { hidden.insert(why) } else { hidden.remove(why) }; restart() }
    private var still: Bool { !hidden.isEmpty || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var quiet: Bool { !lively || ProcessInfo.processInfo.isLowPowerModeEnabled }

    func set(loop new: Action, lively on: Bool) {
        guard new != loop || on != lively else { return }
        loop = new; lively = on; restart()
    }

    func play(_ once: Action) { restart(first: [once]) }
    func react(_ once: Action) { if !quiet { play(once) } }
    func sniff() { if quiet { play(.sniff) } }
    func preview(_ actions: [Action]) { restart(first: actions, preview: true) }

    private func restart(first: [Action] = [], preview: Bool = false) {
        task?.cancel()
        previewMark = nil
        let rest = quiet ? Pose() : loop.rest
        guard !still else { pose = rest; return }
        task = Task { [weak self] in
            for a in first {
                guard let self else { return }
                if preview { self.previewMark = a.mark }
                guard await self.run(Array(preview ? a.frames() : a.moves().flatMap { $0 })) else { return }
                if preview { self.pose = a.rest; guard await Self.wait(0.5) else { return } }
            }
            self?.previewMark = nil
            self?.pose = rest
            var bag: [[Frame]] = []   // every move comes by once before any comes again
            while let self, !self.quiet {
                if bag.isEmpty { bag = self.loop.moves().shuffled() }
                guard await Self.wait(.random(in: self.loop.pause)), await self.run(bag.removeLast()) else { return }
                self.pose = self.loop.rest
            }
        }
    }

    private func run(_ frames: [Frame]) async -> Bool {
        for f in frames { if pose != f.pose { pose = f.pose }; guard await Self.wait(f.seconds) else { return false } }
        return true
    }
    private static func wait(_ s: Double) async -> Bool {
        (try? await Task.sleep(for: .seconds(s), tolerance: .seconds(s > 0.55 ? 0.3 : 0.01))) != nil && !Task.isCancelled
    }
}
