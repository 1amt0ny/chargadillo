// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import Combine
import IOKit
import IOKit.ps
import ServiceManagement
import notify

struct Settings: Codable, Equatable {
    var limit = 80, range = 0, heat = 1
    var heatStop = 35.0, heatResume = 32.0
    var fullRequested = 0, apple = 0
    // The last click on an energy mode. Optional, because older settings files don't have these.
    var powerMode: Int?, powerAdapter: Int?, powerRequested: Double?
    // Charge to full every week. Days: bit 0 = Sunday, 6 = Saturday. Only times after "from" count.
    var scheduleOn: Int?, scheduleDays: Int?, scheduleMinute: Int?, scheduleFrom: Double?
}

struct Status: Codable, Equatable {
    static func load(_ path: String) -> Status? {
        FileManager.default.contents(atPath: path).flatMap { try? JSONDecoder().decode(Status.self, from: $0) }
    }
    static let newest = 8   // the helper version this app comes with
    var version = 0, time = 0, percent = 0
    var adapter = false, charging = false
    var phase = "", target = 80, registered = 0
    var fullActive = false
    var macosFullCharge = 0   // the helper writes this one as a number
    var temperature: Double?
    var error: String?, notice: String?
    var scheduled: Bool?   // the full charge going on comes from the schedule
}

struct Battery: Equatable {
    var percent = 0, cycles = 0, capacity = 0, design = 0, minutes = 0, adapterWatts = 0
    var adapter = false, charging = false
    var batteryWatts = 0.0, systemWatts = 0.0
    var milliamps = 0, fullCharge = 0   // current into the battery, and what it holds when full (mAh)
    // On battery, everything the Mac uses comes out of the battery.
    var powerUse: Double { systemWatts > 0 ? systemWatts : adapter ? 0 : abs(batteryWatts) }
    var health: Int { design > 0 ? min(100, Int((Double(capacity) / Double(design) * 100).rounded())) : 0 }

    // macOS's own estimate counts to 100%. This is the time to a lower target. Up to 80% the current is
    // steady; above that charging slows down, so the rest of macOS's estimate is spread over it.
    func minutes(to target: Int) -> Int {
        guard charging, milliamps > 0, fullCharge > 0, target > percent else { return 0 }
        func steady(_ points: Int) -> Double { Double(points) / 100 * Double(fullCharge) / Double(milliamps) * 60 }
        let from = max(percent, 80)
        guard target > from else { return max(1, Int(steady(target - percent).rounded(.up))) }
        let first = steady(from - percent), rest = max(Double(minutes) - first, steady(100 - from))
        return max(1, Int((first + rest * Double(target - from) / Double(100 - from)).rounded(.up)))
    }

    // The time until the battery is down to a lower level, at what it gives now.
    func minutes(downTo target: Int) -> Int {
        guard !charging, milliamps < -20, fullCharge > 0, target < percent else { return 0 }
        return max(1, Int((Double(percent - target) / 100 * Double(fullCharge) / Double(-milliamps) * 60).rounded(.up)))
    }

    static func read() -> Battery? {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard s != 0 else { return nil }
        defer { IOObjectRelease(s) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(s, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let d = props?.takeRetainedValue() as? [String: Any] else { return nil }
        let data = d["BatteryData"] as? [String: Any] ?? [:], power = d["PowerTelemetryData"] as? [String: Any] ?? [:]
        func int(_ o: [String: Any], _ k: String) -> Int { (o[k] as? NSNumber).map { Int($0.int64Value) } ?? 0 }
        var b = Battery()
        b.percent = int(d, "CurrentCapacity"); b.cycles = int(d, "CycleCount")
        b.capacity = int(data, "NominalChargeCapacity"); b.design = int(data, "DesignCapacity")
        b.adapter = d["ExternalConnected"] as? Bool ?? false; b.charging = d["IsCharging"] as? Bool ?? false
        let m = b.charging ? int(d, "AvgTimeToFull") : int(d, "AvgTimeToEmpty")
        b.minutes = m > 0 && m < 6000 ? m : 0
        b.milliamps = int(d, "Amperage"); b.fullCharge = int(data, "FullChargeCapacity")
        b.batteryWatts = Double(int(d, "Voltage")) * Double(int(d, "Amperage")) / 1_000_000
        b.systemWatts = Double(int(power, "SystemLoad")) / 1000
        b.adapterWatts = int(d["AdapterDetails"] as? [String: Any] ?? [:], "Watts")
        return b
    }
}

// macOS's own Energy Mode, which has a separate choice for battery and charger. Reading it needs no
// special rights. These calls are private, so they are looked up by name: without them the switch is hidden.
struct Energy: Equatable {
    enum Mode: Int, CaseIterable { case automatic = 0, low, high }
    var mode = Mode.automatic
    var choices: [Mode] = []   // what this Mac offers on this power source

    static func read(adapter: Bool) -> Energy {
        typealias Copy = @convention(c) () -> Unmanaged<CFDictionary>?
        typealias Available = @convention(c) (CFString, CFString) -> Bool
        let all = UnsafeMutableRawPointer(bitPattern: -2)   // RTLD_DEFAULT
        guard let c = dlsym(all, "IOPMCopyPMPreferences"), let a = dlsym(all, "IOPMFeatureIsAvailable") else { return Energy() }
        let source = adapter ? "AC Power" : "Battery Power", available = unsafeBitCast(a, to: Available.self)
        guard let prefs = unsafeBitCast(c, to: Copy.self)()?.takeRetainedValue() as? [String: [String: Any]], let p = prefs[source] else { return Energy() }
        // Despite the name, this one holds all three modes: 2 is High Power. "HighPowerMode" stays 0.
        var e = Energy(mode: Mode(rawValue: (p["LowPowerMode"] as? NSNumber)?.intValue ?? 0) ?? .automatic)
        e.choices = [.automatic] + (available("LowPowerMode" as CFString, source as CFString) ? [.low] : [])
            + (available("HighPowerMode" as CFString, source as CFString) ? [.high] : [])
        return e
    }
}

struct Sample: Identifiable { let id: Int, date: Date, percent: Int, temperature: Double }

@MainActor final class Model: ObservableObject {
    static let folder = "/Library/Application Support/ChargeControl"
    @Published var settings = Settings()
    @Published var status: Status?
    @Published var battery = Battery()
    @Published var energy = Energy()
    private var energyHold = Date.distantPast   // a click is on its way to macOS
    @Published var history: [Sample] = []
    @Published var working = false
    @Published var message: String?
    @Published var alDenteRunning = false
    @Published private(set) var login = SMAppService.Status.notRegistered   // as macOS has it, also after a change in System Settings
    enum Look: String, CaseIterable { case lively = "Lively armadillo", calm = "Calm armadillo", plain = "Plain battery" }
    @Published var look = Look(rawValue: UserDefaults.standard.string(forKey: "look") ?? "") ?? .lively {
        didSet { UserDefaults.standard.set(look.rawValue, forKey: "look"); animate() }
    }
    // Only for what is shown. The settings, the helper and the log always use °C.
    enum Degrees: String, CaseIterable { case mac, celsius, fahrenheit }
    @Published var degrees = Degrees(rawValue: UserDefaults.standard.string(forKey: "degrees") ?? "") ?? .mac {
        didSet { UserDefaults.standard.set(degrees.rawValue, forKey: "degrees") }
    }
    static var macUsesFahrenheit: Bool { UnitTemperature(forLocale: .current) == .fahrenheit }   // follows Language & Region
    func temperature(_ celsius: Double, digits: Int = 0) -> String {
        let f = !demo && (degrees == .fahrenheit || degrees == .mac && Self.macUsesFahrenheit)   // the sample picture is always in °C
        return String(format: "%.\(digits)f %@", f ? celsius * 1.8 + 32 : celsius, f ? "°F" : "°C")
    }
    // Exactly what the chosen look does on its own, so the preview list never promises more.
    var previews: [Action] {
        switch look { case .lively: Action.previews; case .calm: [.sniff]; case .plain: [] }
    }
    let animator = Animator()
    private var loop = Action.waiting, lastClick = Date.distantPast
    private var timer: Timer?
    private(set) var activity: Activity?   // what the armadillo in the power flow picture is up to
    let demo: Bool

    init(demo: Bool = false, sample: Sampler = .holding) {
        self.demo = demo
        if demo { loadDemo(sample); return }
        login = SMAppService.mainApp.status
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        timer?.tolerance = 2
        // Hear about the charger right away; the helper's answer follows a moment later.
        let me = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let m = Unmanaged<Model>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated { m.refresh(); DispatchQueue.main.asyncAfter(deadline: .now() + 2) { m.refresh() } }
        }, me)?.takeRetainedValue() { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.opened() }
        }
    }

    var installed: Bool { demo || FileManager.default.fileExists(atPath: "/Library/PrivilegedHelperTools/local.chargecontrol.helper") }
    // The helper writes at least every 25 seconds while the Mac is awake.
    var stale: Bool { !demo && installed && (status.map { Date().timeIntervalSince1970 - Double($0.time) > 90 } ?? true) }

    var needsUpdate: Bool { !demo && installed && !stale && (status?.version ?? 0) < Status.newest }

    func refresh() {
        if demo { return }
        let before = battery
        if let b = Battery.read(), b != battery { activity = .next(after: activity, watts: b.powerUse); battery = b }
        if Date() > energyHold || before.adapter != battery.adapter {
            let e = Energy.read(adapter: battery.adapter)
            if e != energy { energy = e }
        }
        if let d = FileManager.default.contents(atPath: Self.folder + "/config.json"), let s = try? JSONDecoder().decode(Settings.self, from: d), s != settings { settings = s }
        let s = Status.load(Self.folder + "/status.json")
        if s != status { status = s }
        let al = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apphousekitchen.aldente-pro").isEmpty
        if al != alDenteRunning { alDenteRunning = al }
        animate(before: before)
    }

    static var forced: Action?   // only for --cpu
    private func currentLoop() -> Action {
        if let forced = Self.forced { return forced }
        let s = stale ? nil : status
        if battery.adapter {
            if s?.phase == "hot" { return .hot }
            if s?.fullActive == true { return battery.percent >= 100 || (!battery.charging && battery.percent >= 99) ? .tripFull : .trip }
            if battery.charging { return .charging }
            if s?.phase == "draining" { return battery.percent <= 15 ? .low : .battery }
            return s?.phase == "holding" ? .napping : .waiting
        }
        return battery.percent <= 15 ? .low : .battery
    }

    private func animate(before: Battery? = nil) {
        let last = loop
        loop = currentLoop()
        animator.set(loop: look == .plain ? .waiting : loop, lively: look == .lively)
        guard look != .plain, let before, before.design > 0 else { return }
        if before.adapter != battery.adapter { animator.react(battery.adapter ? .plugged : .unplugged); animator.sniff() }
        else if last == .charging && loop == .napping { animator.react(.limit) }
        else if before.percent != battery.percent { animator.sniff() }
    }

    // The panel opened. The armadillo reacts on its own; nothing waits for it.
    private func opened() {
        refresh(); loadHistory(); login = SMAppService.mainApp.status
        guard look != .plain, Date().timeIntervalSince(lastClick) > 2 else { return }
        lastClick = Date(); animator.react(.clicked)
    }

    var mark: Armadillo.Mark {
        if status?.phase == "hot" { return .hot }
        if battery.charging { return .charging }
        return status?.phase == "holding" && battery.adapter ? .holding : .none
    }

    func loadHistory() {
        guard !demo, let text = try? String(contentsOfFile: Self.folder + "/history.csv", encoding: .utf8) else { return }
        let from = Int(Date().timeIntervalSince1970) - 86400
        history = text.split(separator: "\n").suffix(3000).compactMap { line in
            let f = line.split(separator: ",")
            guard f.count >= 3, let t = Int(f[0]), t >= from, let p = Int(f[1]), let c = Double(f[2]) else { return nil }
            return Sample(id: t, date: Date(timeIntervalSince1970: Double(t)), percent: p, temperature: c)
        }
    }

    // Written in place: the file is the user's, the folder around it is not.
    func save(_ change: (inout Settings) -> Void) {
        var s = settings; change(&s); settings = s
        guard !demo, let d = try? JSONEncoder().encode(s) else { return }
        do {
            let h = try FileHandle(forWritingTo: URL(fileURLWithPath: Self.folder + "/config.json"))
            try h.truncate(atOffset: 0); try h.write(contentsOf: d); try h.close()
            message = nil
            notify_post("local.chargecontrol.config")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.refresh() }
        } catch { message = "Could not save the setting: \(error.localizedDescription)" }
    }

    func chargeToFull() { save { $0.fullRequested = Int(Date().timeIntervalSince1970); $0.apple = 0 } }
    // Also stops a scheduled charge that is going on. The next one still comes.
    func cancelFull() { save { $0.fullRequested = 0; $0.scheduleFrom = Date().timeIntervalSince1970 } }

    // Monday at 6:00, until something else is chosen.
    var schedule: (on: Bool, days: Int, minute: Int) { (settings.scheduleOn ?? 0 != 0, settings.scheduleDays ?? 0b10, settings.scheduleMinute ?? 6 * 60) }
    func setSchedule(on: Bool, days: Int? = nil, minute: Int? = nil) {
        let now = Date().timeIntervalSince1970, days = days ?? schedule.days, minute = minute ?? schedule.minute
        let going = on && status?.fullActive == true && status?.scheduled == true   // a charge that is going on isn't cut short by a change for next time
        save {
            $0.scheduleOn = on ? 1 : 0; $0.scheduleDays = days; $0.scheduleMinute = minute; $0.scheduleFrom = now
            if going { $0.fullRequested = Int(now) }
        }
    }
    func nextScheduled(after now: Date = Date()) -> Date? {
        guard schedule.on else { return nil }
        return (0..<7).filter { schedule.days >> $0 & 1 == 1 }.compactMap {
            Calendar.current.nextDate(after: now, matching: DateComponents(hour: schedule.minute / 60, minute: schedule.minute % 60, weekday: $0 + 1), matchingPolicy: .nextTime)
        }.min()
    }

    // Like Apple's battery menu, this sets the mode for the power source in use now.
    func setEnergy(_ mode: Energy.Mode) {
        guard mode != energy.mode else { return }
        let adapter = battery.adapter
        save { $0.powerMode = mode.rawValue; $0.powerAdapter = adapter ? 1 : 0; $0.powerRequested = Date().timeIntervalSince1970 }
        guard !demo, message == nil else { return }
        energy.mode = mode; energyHold = Date().addingTimeInterval(3)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.1) {
            guard Date() > self.energyHold, self.battery.adapter == adapter else { return }   // clicked again, or plugged in or out
            self.refresh()
            if self.energy.mode != mode { self.message = "macOS did not switch the energy mode." }
        }
    }

    // What counts is what macOS says afterwards, not whether the call failed.
    func openAtLogin(_ on: Bool) {
        let me = SMAppService.mainApp
        message = nil
        if on { try? me.register() } else { try? me.unregister() }
        login = me.status
        if on, login == .requiresApproval {
            message = "Turn on Chargadillo under Login Items in System Settings."
            SMAppService.openSystemSettingsLoginItems()
        } else if on != (login == .enabled) { message = "macOS did not turn \(on ? "on" : "off") opening at login. Check Login Items in System Settings." }
    }

    // macOS asks for the administrator password itself; this app never sees it.
    func setUp() {
        let done = !installed ? "The helper is installed." : needsUpdate ? "Helper updated." : "The helper was set up again."
        runScript("install-helper.sh", arguments: [Bundle.main.resourcePath ?? "", String(getuid())], done: done, brief: true)
    }
    func remove() { runScript("uninstall-helper.sh", arguments: [], done: "Removed. Apple's 80% limit is back on.") }

    private func runScript(_ name: String, arguments: [String], done: String, brief: Bool = false) {
        guard let path = Bundle.main.path(forResource: name, ofType: nil) else { return }
        let command = ([path] + arguments).map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        working = true; message = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            var error: NSDictionary?
            NSApp.activate()
            NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges")?.executeAndReturnError(&error)
            self.working = false
            if let e = error { self.message = (e[NSAppleScript.errorNumber] as? Int) == -128 ? nil : (e[NSAppleScript.errorMessage] as? String ?? "It did not work.") }
            else {
                self.message = done
                if brief { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { if self.message == done { self.message = nil } } }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.refresh() }
        }
    }

    // Plugged in above the limit: the battery is used down to the recharge level, then charged to the limit.
    // The helper's own target can be a little lower near the end, so what is shown comes from the settings.
    var recharge: Int { max(15, settings.limit - settings.range) }
    var goingDown: Bool { battery.adapter && !stale && status?.phase == "draining" }

    // Plugged in, but macOS runs the Mac from the battery until the shown level is down to the target.
    var usingBattery: Bool { battery.adapter && !battery.charging && battery.batteryWatts <= -0.5 }

    // The last line of the details: time left on battery, or until charging stops. Nothing while holding.
    var time: (label: String, minutes: Int)? {
        let b = battery
        if goingDown {
            let m = b.minutes(downTo: recharge)
            return m > 0 ? ("Until \(recharge)%", m) : nil
        }
        guard b.charging else { return b.minutes > 0 ? ("Time left", b.minutes) : nil }
        if let s = status, installed, s.target < 100, s.macosFullCharge == 0 {
            let m = b.minutes(to: s.target)
            return m > 0 ? ("Until \(s.target)%", m) : nil
        }
        return b.minutes > 0 ? ("Until full", b.minutes) : nil
    }

    // Uses the same battery reading as the details, so the two agree. macOS can take a minute or two to
    // stop, and may top the battery up for a moment to the level it is holding.
    var headline: String {
        guard installed else { return "Not set up yet" }
        guard let s = status, !stale else { return "The helper isn't answering" }
        if s.macosFullCharge != 0 && !s.fullActive { return "macOS is charging to full on its own" }
        switch s.phase {
        case "holding": return usingBattery ? "Plugged in, using the battery for now" : !battery.charging ? "Holding at \(s.percent)%" : s.target >= battery.percent ? "Topping up, stops at \(s.target)%" : "Stopping at \(battery.percent)%"
        case "draining": return "Using the battery down to \(recharge)%" + (recharge < settings.limit ? ", then charging to \(settings.limit)%" : "")
        case "hot": return (battery.charging ? "Pausing" : "Paused") + ": battery is warm" + (s.temperature.map { " (\(temperature($0)))" } ?? "")
        case "full": return s.percent >= 100 ? "Full, ready to go" : "Charging to full"
        case "charging": return battery.charging ? "Charging to \(s.target)%" : "Waiting to charge to \(s.target)%"
        case "apple": return "Apple's 80% limit is in charge"
        default: return s.fullActive ? "On battery, will charge to full" : "On battery"
        }
    }

    enum Sampler: String, CaseIterable { case holding, charging, battery, down, both, hot, low, scheduled }   // the sample pictures
    private func loadDemo(_ sample: Sampler) {
        func b(_ percent: Int, _ adapter: Bool, _ into: Double, _ system: Double) -> Battery {
            Battery(percent: percent, cycles: 6, capacity: 6232, design: 6249, minutes: into > 0 ? 64 : adapter ? 0 : 412, adapterWatts: adapter ? 96 : 0, adapter: adapter, charging: into > 0,
                    batteryWatts: into, systemWatts: system, milliamps: Int(into * 81), fullCharge: 6100)
        }
        var phase = "holding", target = 70
        settings.limit = 70
        switch sample {
        case .holding: battery = b(70, true, 0, 7.6)
        case .charging: battery = b(56, true, 65.8, 23.6); phase = "charging"
        case .battery: battery = b(64, false, -8.2, 8.2); phase = "battery"
        case .down: battery = b(83, true, -14.6, 15.0); phase = "draining"
        case .both: battery = b(66, true, -21.3, 112); phase = "holding"; target = 66
        case .hot: battery = b(61, true, 0, 34.5); phase = "hot"; target = 61
        case .low: battery = b(12, false, -9.7, 9.7); phase = "battery"
        case .scheduled: battery = b(78, true, 48.7, 14.2); phase = "full"; target = 100
        }
        activity = .next(after: nil, watts: battery.powerUse)
        if sample != .holding { settings.scheduleOn = 1 }
        energy.choices = Energy.Mode.allCases
        status = Status(time: 0, percent: battery.percent, adapter: battery.adapter, charging: battery.charging, phase: phase, target: target, registered: target,
                        fullActive: sample == .scheduled, temperature: sample == .hot ? 35.6 : 30.4, scheduled: sample == .scheduled)
        history = (0..<96).map { i in
            let p = i < 40 ? 85 - i : i < 65 ? 45 + (i - 40) : 70
            return Sample(id: i, date: Date().addingTimeInterval(Double(i - 95) * 900), percent: p, temperature: 30)
        }
    }
}
