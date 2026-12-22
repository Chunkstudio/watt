import AppKit
import IOKit
import ServiceManagement

final class Watt: NSObject, NSApplicationDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var timer: Timer?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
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
        item.button?.title = " \(pct) · \(power)"
        let menu = NSMenu()
        func line(_ title: String) { let x = NSMenuItem(title: title, action: nil, keyEquivalent: ""); x.isEnabled = false; menu.addItem(x) }
        line("WATT / \(pct)")
        line(p.isEmpty ? "Sensori non disponibili" : charging ? "In ricarica" : plugged ? "Alimentatore collegato" : "A batteria")
        menu.addItem(.separator())
        line("Potenza netta batteria: \(power)")
        line("+ ricarica / − scarica")
        if let v = n("Voltage") { line(String(format: "Tensione: %.2f V", v/1000)) }
        if let a = current("InstantAmperage") ?? current("Amperage") { line(String(format: "Corrente: %+.2f A", a/1000)) }
        if let t = n("Temperature"), t > 0, t < 10000 { line(String(format: "Temperatura: %.1f °C", t/100)) }
        if let c = n("CycleCount") { line(String(format: "Cicli: %.0f", c)) }
        if let a = n("AppleRawMaxCapacity"), let b = n("DesignCapacity"), b > 0 { line(String(format: "Capacità stimata: %.0f%%", a/b*100)) }
        if plugged, let adapter = p["AdapterDetails"] as? [String: Any], let w = adapter["Watts"] as? NSNumber { line("Alimentatore nominale: \(w) W") }
        menu.addItem(.separator())
        let login = NSMenuItem(title: "Avvia al login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self; login.state = SMAppService.mainApp.status == .enabled ? .on : .off; menu.addItem(login)
        let quit = NSMenuItem(title: "Esci da Watt", action: #selector(quitApp), keyEquivalent: "q"); quit.target = self; menu.addItem(quit)
        item.menu = menu
    }
    @objc func toggleLogin() {
        do { if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() } }
        catch { let alert = NSAlert(); alert.messageText = "Avvio automatico non disponibile"; alert.informativeText = error.localizedDescription; alert.runModal() }
        refresh()
    }
    @objc func quitApp() { NSApp.terminate(nil) }
}
let app = NSApplication.shared
let delegate = Watt()
app.delegate = delegate
app.run()
