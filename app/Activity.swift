// SPDX-License-Identifier: GPL-2.0-only

// What the armadillo in the power flow picture is up to: curled up in its burrow while the Mac idles, out and about while it works.
enum Activity: Int, CaseIterable {
    case rest, sniff, dig, run
    // Watts at which it goes up a level, and the lower ones at which it comes back down, so power that hovers around one level
    // does not send it back and forth. An idle MacBook Pro with its screen on uses 5 to 9 W.
    static let up = [11.0, 22, 42], down = [9.0, 18, 35]
    static func next(after last: Activity?, watts: Double) -> Activity {
        let reached = up.filter { watts >= $0 }.count, kept = down.filter { watts >= $0 }.count
        return Activity(rawValue: min(max(last?.rawValue ?? 0, reached), kept)) ?? .rest
    }
    var outside: Bool { self != .rest }
}
