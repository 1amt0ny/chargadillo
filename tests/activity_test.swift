// SPDX-License-Identifier: GPL-2.0-only
// The levels of the power flow picture: which activity goes with how many watts, and that it does not flip back and forth.
@main struct ActivityTest {
    static func main() {
        var checks = 0, failed = 0
        func check(_ what: String, _ got: [Activity], _ want: [Activity]) { checks += 1; if got != want { failed += 1; print("FAIL \(what): \(got)") } }
        func day(_ watts: [Double]) -> [Activity] { var a: Activity?; return watts.map { let n = Activity.next(after: a, watts: $0); a = n; return n } }

        check("first reading", [0, 7.6, 10.9, 11, 21.9, 22, 41.9, 42, 140].map { Activity.next(after: nil, watts: $0) }, [.rest, .rest, .rest, .sniff, .sniff, .dig, .dig, .run, .run])
        check("hovers around the first level", day([10.5, 11.2, 10.4, 11.1, 9.3, 10.8, 11.5]), [.rest, .sniff, .sniff, .sniff, .sniff, .sniff, .sniff])
        check("hovers around the second level", day([21, 22.5, 20, 23, 18.2, 21.9]), [.sniff, .dig, .dig, .dig, .dig, .dig])
        check("hovers around the third level", day([41, 43, 38, 42, 35.5, 41]), [.dig, .run, .run, .run, .run, .run])
        check("comes back down", day([60, 34.9, 17.9, 8.9]), [.run, .dig, .sniff, .rest])
        check("skips levels", day([6, 90, 6, 30, 5]), [.rest, .run, .rest, .dig, .rest])
        for last in Activity.allCases {   // more watts never mean less to do
            let all = (0...1500).map { Activity.next(after: last, watts: Double($0) / 10).rawValue }
            checks += 1; if zip(all, all.dropFirst()).contains(where: { $0 > $1 }) { failed += 1; print("FAIL order after \(last)") }
        }
        print("\(checks) activity checks, \(failed) failed")
        if failed > 0 { fatalError() }
    }
}
