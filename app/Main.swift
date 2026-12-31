// SPDX-License-Identifier: GPL-2.0-only
import ServiceManagement
import SwiftUI

@main struct Entry {
    @MainActor static func main() {
        let a = CommandLine.arguments
        if a.count >= 3, a[1] == "--snapshot" { snapshot(to: a[2], a.count > 3 ? Model.Sampler(rawValue: a[3]) ?? .holding : .holding, look: a.count > 4 ? a[4] : nil); return }
        if a.count >= 3, a[1] == "--burrow" { Render.burrow(to: a[2], dark: a.last != "light"); return }
        if a.count >= 3, a[1] == "--panel" { Render.panel(to: a[2], dark: a.last != "light"); return }
        if a.count >= 3, a[1] == "--moves" { Render.moves(to: a[2], dark: a.last != "light"); return }
        if a.count >= 3, a[1] == "--day" { Render.day(to: a[2], dark: a.last != "light"); return }
        if a.count == 3, a[1] == "--frames" { Render.frames(to: a[2]); return }
        if a.count == 3, a[1] == "--overview" { Render.overview(to: a[2]); return }
        if a.count == 2, a[1] == "--check" {   // can the app read what the helper writes?
            let s = Status.load(Model.folder + "/status.json")
            print(s.map { "\($0)" } ?? "cannot read the helper's status"); print("stale: \(Model().stale), headline: \(Model().headline)")
            let m = Model(); print("temperature shown as \(m.temperature(m.status?.temperature ?? 0, digits: 1)), heat pause as \(m.temperature(m.settings.heatStop)), stored as \(m.settings.heatStop) °C")
            for adapter in [false, true] { let e = Energy.read(adapter: adapter); print("energy mode on \(adapter ? "charger" : "battery"): \(e.mode), offers \(e.choices)") }
            print("open at login: \(loginText(m.login))")
            return
        }
        if a.count == 3, a[1] == "--login" {   // the same as the menu item: on or off
            let m = Model(); m.openAtLogin(a[2] == "on")
            print("open at login: \(loginText(m.login))\(m.message.map { ", " + $0 } ?? "")")
            return
        }
        if a.count == 2, a[1] == "--energy-check" {   // tries every energy mode for the power source in use, then puts yours back
            let m = Model(), before = m.energy.mode
            guard m.installed, !m.stale, !m.needsUpdate else { print("the helper is missing, not answering or too old"); return }
            for mode in m.energy.choices.filter({ $0 != before }) + [before] {
                m.setEnergy(mode)
                RunLoop.main.run(until: Date().addingTimeInterval(4))
                print("\(mode): \(Energy.read(adapter: m.battery.adapter).mode == mode ? "ok" : "NOT SET"), Low Power Mode flag \(ProcessInfo.processInfo.isLowPowerModeEnabled)\(m.message.map { ", " + $0 } ?? "")")
            }
            return
        }
        if a.count == 3, a[1] == "--live-check" {   // what the real menu bar item looks like, then quit
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                for w in NSApp.windows { print(type(of: w), w.frame) }
                if let v = NSApp.windows.first(where: { "\(type(of: $0))".contains("StatusBar") })?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: a[2]))
                }
                exit(0)
            }
        }
        if a.count == 3, a[1] == "--cpu", let act = Action(rawValue: a[2]) {   // processor use of one state in the menu bar, then quit
            Model.forced = act
            func used() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                let from = used()
                DispatchQueue.main.asyncAfter(deadline: .now() + 30) { print(String(format: "%@: %.1f%% of one core", act.rawValue, (used() - from) / 30 * 100)); exit(0) }
            }
        }
        ChargadilloApp.main()
    }

    private static func loginText(_ s: SMAppService.Status) -> String {
        switch s { case .enabled: "on"; case .notRegistered: "off"; case .requiresApproval: "waiting for approval in System Settings"; case .notFound: "off, not known to macOS"; @unknown default: "unknown" }
    }

    // Draws the panel with made-up numbers, to check the layout without a helper. After the file name: which sample, then light or dark.
    @MainActor static func snapshot(to path: String, _ sample: Model.Sampler, look: String?) {
        let app = NSApplication.shared
        if let look { app.appearance = NSAppearance(named: look == "light" ? .aqua : .darkAqua) }
        let view = NSHostingView(rootView: Panel(model: Model(demo: true, sample: sample)).background(Color(nsColor: .windowBackgroundColor)))
        view.frame.size = view.fittingSize
        let w = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentView = view
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))
        view.frame.size = view.fittingSize; w.setContentSize(view.fittingSize); view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

struct ChargadilloApp: App {
    @StateObject private var model = Model()
    var body: some Scene {
        MenuBarExtra { Panel(model: model) } label: {
            MenuLabel(model: model, animator: model.animator)
        }.menuBarExtraStyle(.window)
    }
}

struct MenuLabel: View {
    @ObservedObject var model: Model
    @ObservedObject var animator: Animator
    var body: some View {
        if model.look == .plain {
            Image(systemName: icon)
            Text("\(model.battery.percent)%")
        } else {
            Image(nsImage: Armadillo.cached(percent: model.battery.percent, mark: animator.previewMark ?? model.mark, pose: animator.pose))
        }
    }
    private var icon: String {
        switch model.status?.phase {
        case "hot": "thermometer.high"
        case "full": "bolt.fill"
        case "holding": "pause.circle"
        default: model.battery.charging ? "bolt.fill" : "battery.75percent"
        }
    }
}
