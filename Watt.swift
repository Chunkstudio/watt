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
        popover.contentSize = NSSize(width: 320, height: 360)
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
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Batteria").font(.headline)
                Spacer()
                Text("Watt").font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(model.percent.map { String(format: "%.0f%%", $0) } ?? "—%")
                        .font(.system(size: 32, weight: .semibold, design: .rounded)).monospacedDigit()
                    Spacer()
                    Image(systemName: model.charging ? "battery.100.bolt" : "battery.100")
                        .font(.system(size: 28)).foregroundStyle(model.charging ? Color.green : Color.secondary)
                }
                ProgressView(value: (model.percent ?? 0) / 100).tint(model.charging ? .green : .accentColor)
                Text(model.status).font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 5) {
                Label("Potenza netta batteria", systemImage: "bolt.fill").font(.caption).foregroundStyle(.secondary)
                Text(model.power).font(.system(size: 36, weight: .medium, design: .rounded)).monospacedDigit()
                    .foregroundStyle(model.charging ? Color.green : Color.primary)
                Text("+ ricarica  /  − scarica").font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
            VStack(spacing: 7) {
                ForEach(model.details, id: \.self) { detail in
                    let parts = detail.components(separatedBy: ": ")
                    HStack {
                        Text(parts.first ?? detail).foregroundStyle(.secondary)
                        Spacer()
                        Text(parts.dropFirst().joined(separator: ": ")).monospacedDigit()
                    }.font(.system(size: 12))
                }
            }
            Divider()
            HStack {
                Toggle("Avvia al login", isOn: Binding(get: { model.loginEnabled }, set: { _ in login() }))
                    .toggleStyle(.switch).controlSize(.small).font(.caption)
                Spacer()
                Button(action: quit) { Image(systemName: "power") }.buttonStyle(.borderless).help("Esci da Watt")
            }
        }
        .padding(18)
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
    }
}
let app = NSApplication.shared
let delegate = Watt()
app.delegate = delegate
app.run()
