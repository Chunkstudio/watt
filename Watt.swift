import AppKit
import SwiftUI
import IOKit
import ServiceManagement

final class Watt: NSObject, NSApplicationDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var timer: Timer?
    let popover = NSPopover()
    let model = WattModel()
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        popover.behavior = .transient
        popover.contentSize = NSSize(width: 320, height: 480)
        popover.contentViewController = NSHostingController(rootView: WattPanel(model: model, login: { [weak self] in self?.toggleLogin() }, quit: { [weak self] in self?.quitApp() }))
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer!, forMode: .common)
    }
    func properties() -> [String: Any] {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return [:] }
        defer { IOObjectRelease(service) }
        var result: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &result, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return [:] }
        return result?.takeRetainedValue() as? [String: Any] ?? [:]
    }
    func refresh() {
        let p = properties()
        func n(_ key: String) -> Double? { (p[key] as? NSNumber)?.doubleValue }
        func current(_ key: String) -> Double? {
            guard let v = p[key] as? NSNumber else { return nil }
            let raw = v.uint64Value
            if raw <= UInt64(UInt32.max) && raw > UInt64(Int32.max) { return Double(Int32(bitPattern: UInt32(raw))) }
            return Double(Int64(bitPattern: raw))
        }
        let plugged = (p["ExternalConnected"] as? NSNumber)?.boolValue ?? false
        let charging = (p["IsCharging"] as? NSNumber)?.boolValue ?? false
        let percent: Double? = { guard let a = n("CurrentCapacity"), let b = n("MaxCapacity"), b > 0 else { return nil }; return min(100, max(0, a/b*100)) }()
        let watts: Double? = { guard let a = current("InstantAmperage") ?? current("Amperage"), let v = n("Voltage"), v > 0, v < 30000, abs(a) < 30000 else { return nil }; return a*v/1_000_000 }()
        let pct = percent.map { String(format: "%.0f%%", $0) } ?? "—%"
        let power = watts.map { String(format: "%+.1f W", $0) } ?? "— W"
        let symbol = charging ? "battery.100.bolt" : (percent ?? 0) >= 75 ? "battery.100" : (percent ?? 0) >= 40 ? "battery.50" : (percent ?? 0) >= 15 ? "battery.25" : "battery.0"
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Batteria")
        item.button?.imagePosition = .imageLeft
        item.button?.title = " \(pct)"
        var details: [String] = []
        func line(_ title: String) { details.append(title) }
        if let v = n("Voltage") { line(String(format: "Tensione: %.2f V", v/1000)) }
        if let a = current("InstantAmperage") ?? current("Amperage") { line(String(format: "Corrente: %+.2f A", a/1000)) }
        if let t = n("Temperature"), t > 0, t < 10000 { line(String(format: "Temperatura: %.1f °C", t/100)) }
        if let c = n("CycleCount") { line(String(format: "Cicli: %.0f", c)) }
        if let a = n("AppleRawMaxCapacity"), let b = n("DesignCapacity"), b > 0 { line(String(format: "Capacità stimata: %.0f%%", a/b*100)) }
        if plugged, let adapter = p["AdapterDetails"] as? [String: Any], let w = adapter["Watts"] as? NSNumber { line("Alimentatore nominale: \(w) W") }
        let telemetry = p["PowerTelemetryData"] as? [String: Any] ?? [:]
        func powerValue(_ key: String) -> Double? { (telemetry[key] as? NSNumber).map { $0.doubleValue / 1000 } }
        model.input = plugged ? powerValue("SystemPowerIn") : nil
        model.load = powerValue("SystemLoad")
        model.battery = watts
        model.nominal = plugged ? ((p["AdapterDetails"] as? [String: Any])?["Watts"] as? NSNumber)?.doubleValue : nil
        model.plugged = plugged
        model.percent = percent
        model.power = power
        model.charging = charging
        model.status = p.isEmpty ? "Sensori non disponibili" : charging ? "In ricarica" : plugged ? "Alimentatore collegato" : "A batteria"
        model.details = details
        model.loginEnabled = SMAppService.mainApp.status == .enabled
    }
    @objc func togglePopover() {
        if popover.isShown { popover.performClose(nil) }
        else if let button = item.button { popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY) }
    }
    @objc func toggleLogin() {
        do { if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() } }
        catch { let alert = NSAlert(); alert.messageText = "Avvio automatico non disponibile"; alert.informativeText = error.localizedDescription; alert.runModal() }
        refresh()
    }
    @objc func quitApp() { NSApp.terminate(nil) }
}
final class WattModel: ObservableObject {
    @Published var input: Double?
    @Published var load: Double?
    @Published var battery: Double?
    @Published var nominal: Double?
    @Published var plugged = false
    @Published var percent: Double?
    @Published var power = "— W"
    @Published var charging = false
    @Published var status = ""
    @Published var details: [String] = []
    @Published var loginEnabled = false
}

struct WattPanel: View {
    @ObservedObject var model: WattModel
    let login: () -> Void
    let quit: () -> Void
    @State private var expanded = false
    func watts(_ value: Double?) -> String {
        value.map { String(format: "%.1f W", $0) } ?? "— W"
    }
    func tile(_ title: String, _ symbol: String, _ value: Double?, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol).font(.caption)
            Text(watts(value)).font(.system(size: 24, weight: .semibold, design: .rounded)).monospacedDigit()
        }.foregroundStyle(color).frame(maxWidth: .infinity, alignment: .leading)
        .padding(12).background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 13))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Text("Watt").font(.headline); Spacer(); Text(model.status).font(.caption).foregroundStyle(.secondary) }
            VStack(alignment: .leading, spacing: 8) {
                Label("Potenza in ingresso", systemImage: "bolt.fill").font(.caption).foregroundStyle(.secondary)
                Text(model.plugged ? watts(model.input) : "A batteria").font(.system(size: 43, weight: .semibold, design: .rounded)).monospacedDigit()
                if let nominal = model.nominal, nominal > 0 {
                    HStack { Text("Alimentatore"); Spacer(); Text(watts(nominal)) }.font(.caption)
                    if let input = model.input {
                        ProgressView(value: min(1, max(0, input / nominal))).tint(.blue)
                        Text(String(format: "%.0f%% della potenza nominale", input / nominal * 100)).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 15))
            HStack(spacing: 10) {
                tile("Consumo Mac", "laptopcomputer", model.load, .blue)
                tile((model.battery ?? 0) < -0.5 ? "Scarica batteria" : "Ricarica batteria", "battery.100", model.battery, (model.battery ?? 0) < -0.5 ? .orange : .green)
            }
            if model.plugged, let battery = model.battery, battery < -1 {
                Label("La batteria si scarica anche con alimentatore collegato.", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Image(systemName: model.charging ? "battery.100.bolt" : "battery.100").foregroundStyle(.green)
                Text("MacBook").font(.subheadline)
                Spacer()
                Text(model.percent.map { String(format: "%.0f%%", $0) } ?? "—%").font(.headline).monospacedDigit()
            }
            if let percent = model.percent { ProgressView(value: percent / 100).tint(.green) }
            Divider()
            DisclosureGroup("Dettagli batteria", isExpanded: $expanded) {
                VStack(spacing: 7) {
                    ForEach(model.details, id: \.self) { detail in
                        Text(detail).font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.padding(.top, 8)
            }.font(.subheadline)
            Divider()
            HStack {
                Toggle("Avvia al login", isOn: Binding(get: { model.loginEnabled }, set: { _ in login() })).toggleStyle(.switch).controlSize(.small).font(.caption)
                Spacer()
                Button(action: quit) { Image(systemName: "power") }.buttonStyle(.borderless).help("Esci da Watt")
            }
        }.padding(18).frame(width: 350).fixedSize(horizontal: false, vertical: true)
    }
}
let app = NSApplication.shared
let delegate = Watt()
app.delegate = delegate
app.run()
