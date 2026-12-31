// SPDX-License-Identifier: GPL-2.0-only
import Charts
import SwiftUI

@MainActor final class PanelState: ObservableObject {
    @Published var limit = 80.0
    @Published var dragging = false
    @Published var confirmRemove = false
}

struct Panel: View {
    @ObservedObject var model: Model
    // SwiftUI's State needs full Xcode to build on this SDK, so view state lives in an object.
    @StateObject private var ui: PanelState
    private let slider: LimitSliderState?   // only for pictures

    init(model: Model, state: PanelState? = nil, slider: LimitSliderState? = nil) {
        self.model = model; self.slider = slider
        _ui = StateObject(wrappedValue: state ?? PanelState())
    }

    private var fullActive: Bool { model.status?.fullActive ?? false }
    private var appleMode: Bool { model.settings.apple != 0 }
    private var flow: LimitSlider.Flow { model.battery.charging ? .charging : model.battery.adapter && !model.usingBattery ? .resting : .draining }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if model.battery.powerUse > 0 { PowerFlow(battery: model.battery, activity: model.activity ?? .rest, hot: model.status?.phase == "hot") }
            if !model.installed { setup } else { controls; if model.energy.choices.count > 1 { energy } }
            if model.needsUpdate {
                VStack(alignment: .leading, spacing: 8) {
                    Text("A helper update is ready. macOS will ask for your password.").font(.callout).fixedSize(horizontal: false, vertical: true)
                    Button("Update Helper…") { model.setUp() }.buttonStyle(.borderedProminent).disabled(model.working)
                }
            }
            Divider()
            metrics
            if !model.history.isEmpty { chart }
            notes
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 320)
        .onAppear { ui.limit = Double(model.settings.limit); model.refresh(); model.loadHistory() }
        .onChange(of: model.settings.limit) { _, v in if !ui.dragging { ui.limit = Double(v) } }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(model.battery.percent)%").font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(model.headline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Chargadillo needs a small helper to set limits below 80%. macOS will ask for your password once.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Button("Set Up…") { model.setUp() }.buttonStyle(.borderedProminent).disabled(model.working)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Charge limit"); Spacer()
                    Text(ui.limit >= 100 ? "No limit" : "\(Int(ui.limit))%").monospacedDigit().fontWeight(.medium)
                }
                LimitSlider(limit: $ui.limit, charge: model.battery.percent, flow: flow, limited: !fullActive, state: slider) { editing in
                    ui.dragging = editing
                    if !editing { model.save { $0.limit = Int(ui.limit) } }
                }
            }
            HStack {
                Text("Recharge").help("The level where charging starts again. Above the limit, your Mac first uses the battery down to this level, also when it is plugged in.")
                Spacer()
                Picker("Recharge", selection: Binding(get: { model.settings.range }, set: { v in model.save { $0.range = v } })) {
                    Text("Right away").tag(0)
                    ForEach([5, 10, 20], id: \.self) { Text("At \(max(15, model.settings.limit - $0))%").tag($0) }
                }.labelsHidden().fixedSize()
            }
            HStack {
                Toggle("Pause when hot", isOn: Binding(get: { model.settings.heat != 0 }, set: { v in model.save { $0.heat = v ? 1 : 0 } }))
                Spacer()
                Stepper(model.temperature(model.settings.heatStop), value: Binding(get: { model.settings.heatStop }, set: { v in
                    model.save { $0.heatStop = v; $0.heatResume = v - 3 }
                }), in: 30...42).monospacedDigit().disabled(model.settings.heat == 0)
            }
            Button { fullActive ? model.cancelFull() : model.chargeToFull() } label: {
                Text(fullActive ? "Stop Charging to Full" : "Charge to Full for a Trip").frame(maxWidth: .infinity)
            }.controlSize(.large)
            if fullActive {
                Text((model.status?.scheduled == true ? "This is the scheduled charge. " : "") + "Your \(model.settings.limit)% limit comes back when you unplug after it's full.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            schedule
        }.disabled(appleMode)
    }

    // Weekdays start where the Mac's Language & Region setting starts the week.
    private var schedule: some View {
        let s = model.schedule, calendar = Calendar.current
        return VStack(alignment: .leading, spacing: 8) {
            Toggle("Charge to full on a schedule", isOn: Binding(get: { s.on }, set: { model.setSchedule(on: $0, days: s.days == 0 ? 0b10 : s.days) }))
                .help("Works like Charge to Full for a Trip: your limit comes back when you unplug after it's full, or after 24 hours. A sleeping Mac starts at its next short wake, usually within 15 minutes.")
            if s.on {
                HStack(spacing: 4) {
                    ForEach(0..<7, id: \.self) { i in
                        let day = (i + calendar.firstWeekday - 1) % 7, chosen = s.days >> day & 1 == 1
                        Button { model.setSchedule(on: true, days: s.days ^ 1 << day) } label: {
                            Text(calendar.veryShortStandaloneWeekdaySymbols[day]).font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(chosen ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                                .frame(width: 23, height: 23).background(chosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: Circle()).contentShape(Circle())
                        }.buttonStyle(.plain).accessibilityLabel(calendar.standaloneWeekdaySymbols[day]).accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                    Spacer(minLength: 0)
                    DatePicker("Starts at", selection: Binding(get: { calendar.startOfDay(for: Date()).addingTimeInterval(Double(s.minute) * 60) }, set: {
                        let t = calendar.dateComponents([.hour, .minute], from: $0)
                        model.setSchedule(on: true, minute: (t.hour ?? 6) * 60 + (t.minute ?? 0))
                    }), displayedComponents: .hourAndMinute).datePickerStyle(.stepperField).labelsHidden().fixedSize()
                }
                if s.days == 0 {   // on the way from one day to another
                    Text("Pick at least one day.").font(.caption).foregroundStyle(.secondary)
                } else if model.status?.scheduled != true, let next = model.nextScheduled() {   // not while it is going on
                    Text("Starts \(day(next)) at \(next.formatted(date: .omitted, time: .shortened)). If your Mac is unplugged then, it starts when you plug in, up to 12 hours later.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }.disabled(model.stale || (model.status?.version ?? 0) < 8 && !model.demo)   // older helpers don't know it
    }

    private func day(_ d: Date) -> String {
        let c = Calendar.current, name = d.formatted(.dateTime.weekday(.wide))
        return c.isDateInToday(d) ? "today" : c.isDateInTomorrow(d) ? "tomorrow" : c.component(.weekday, from: d) == c.component(.weekday, from: Date()) ? "next \(name)" : name
    }

    private var energy: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Energy mode"); Spacer()
                Text(model.battery.adapter ? "On charger" : "On battery").foregroundStyle(.secondary)
            }.help("Same setting as in Apple's battery menu. macOS keeps one choice for battery and one for the charger.")
            Picker("Energy mode", selection: Binding(get: { model.energy.mode }, set: { model.setEnergy($0) })) {
                ForEach(model.energy.choices, id: \.self) { Text($0 == .low ? "Low Power" : $0 == .high ? "High Power" : "Automatic").tag($0) }
            }.pickerStyle(.segmented).buttonSizing(.flexible).labelsHidden().disabled(model.stale || (model.status?.version ?? 0) < 3 && !model.demo)   // older helpers can't switch it
        }
    }

    private var metrics: some View {
        let b = model.battery
        return Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            row("Battery health", "\(b.health)%  (\(b.capacity) of \(b.design) mAh)")
            row("Cycle count", "\(b.cycles)")
            row("Temperature", model.status?.temperature.map { model.temperature($0, digits: 1) } ?? (model.installed ? "No sensor reading" : "After set up"))
            // The power flow picture has these numbers. It needs to know what the Mac uses.
            if b.powerUse == 0 && b.adapter && abs(b.batteryWatts) >= 0.1 { row(b.batteryWatts > 0 ? "Going into battery" : "Coming from battery", String(format: "%.1f W", abs(b.batteryWatts))) }
            if b.adapter && b.adapterWatts > 0 { row("Charger rating", "\(b.adapterWatts) W").help("The most this charger can give.") }
            if let t = model.time { row(t.label, String(format: "%d:%02d", t.minutes / 60, t.minutes % 60)) }
        }.font(.callout)
    }

    private func row(_ name: String, _ value: String) -> some View {
        GridRow { Text(name).foregroundStyle(.secondary); Text(value).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing) }
    }

    private var chart: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Last 24 hours").font(.caption).foregroundStyle(.secondary)
            Chart(model.history) { LineMark(x: .value("Time", $0.date), y: .value("Charge", $0.percent)) }
                .chartYScale(domain: 0...100)
                .chartYAxis { AxisMarks(values: [0, 50, 100]) }
                .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 6)) { AxisGridLine(); AxisValueLabel(format: .dateTime.hour()) } }
                .frame(height: 70)
                .accessibilityLabel("Battery level over the last 24 hours")
        }
    }

    @ViewBuilder private var notes: some View {
        let lines = [model.message, model.stale ? "Try Set Up Again in the menu below." : model.status?.error, model.status?.notice,
                     model.alDenteRunning ? "AlDente is open. Quit it, or the two will fight over the limit." : nil].compactMap { $0 }
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines, id: \.self) { Text($0).font(.caption).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }

    private var footer: some View {
        HStack {
            Menu("Options") {
                // The words say it too, because a missing check mark is easy to overlook.
                Toggle("Open at login: \(model.login == .enabled ? "On" : "Off")", isOn: Binding(get: { model.login == .enabled }, set: { model.openAtLogin($0) }))
                Picker("Menu bar icon", selection: $model.look) { ForEach(Model.Look.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                Picker("Temperature unit", selection: $model.degrees) {
                    Text("Same as this Mac (\(Model.macUsesFahrenheit ? "°F" : "°C"))").tag(Model.Degrees.mac)
                    Text("Celsius").tag(Model.Degrees.celsius); Text("Fahrenheit").tag(Model.Degrees.fahrenheit)
                }
                if !model.previews.isEmpty {
                    Menu("Preview actions") {
                        if model.previews.count > 1 {
                            Button("All") { model.animator.preview(model.previews) }
                            Divider()
                        }
                        ForEach(model.previews) { a in Button(a.rawValue) { model.animator.preview([a]) } }
                    }.disabled(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                }
                if model.installed {
                    Toggle("Use Apple's 80% limit instead: \(appleMode ? "On" : "Off")", isOn: Binding(get: { appleMode }, set: { on in
                        model.save { $0.apple = on ? 1 : 0; $0.scheduleFrom = Date().timeIntervalSince1970; if on { $0.fullRequested = 0 } }
                    }))
                    Divider()
                    Button("Set Up Again…") { model.setUp() }
                    Button("Remove Helper…") { ui.confirmRemove = true }
                }
            }.fixedSize()
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
        }
        .confirmationDialog("Remove the helper and go back to Apple's 80% limit?", isPresented: $ui.confirmRemove) {
            Button("Remove") { model.remove() }
        }
    }
}
