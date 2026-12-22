import AppKit
import SwiftUI
import IOKit
import ServiceManagement

final class Watt: NSObject, NSApplicationDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var timer: Timer?
    let popover = NSPopover()
    let model = WattModel()
    var deviceTimer: Timer?
    var scanning = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        popover.behavior = .transient
        popover.contentSize = NSSize(width: 360, height: 615)
        popover.contentViewController = NSHostingController(rootView: WattPanel(model: model, login: { [weak self] in self?.toggleLogin() }, quit: { [weak self] in self?.quitApp() }, resize: { [weak self] height in
            guard let self, abs(self.popover.contentSize.height - height) >= 1 else { return }
            self.popover.contentSize = NSSize(width: 360, height: height)
        }))
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        refresh()
        scanDevices()
        deviceTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.scanDevices() }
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
        let connected = (p["ExternalConnected"] as? NSNumber)?.boolValue
        let plugged = connected == true
        let charging = (p["IsCharging"] as? NSNumber)?.boolValue
        let percent: Double? = { guard let a = n("CurrentCapacity"), let b = n("MaxCapacity"), b > 0 else { return nil }; return min(100, max(0, a/b*100)) }()
        let watts: Double? = { guard let a = current("InstantAmperage") ?? current("Amperage"), let v = n("Voltage"), v > 0, v < 30000, abs(a) < 30000 else { return nil }; return a*v/1_000_000 }()
        let pct = percent.map { String(format: "%.0f%%", $0) } ?? "—%"
        var details: [String] = []
        func line(_ title: String) { details.append(title) }
        if let v = n("Voltage") { line(String(format: "Tensione: %.2f V", v/1000)) }
        if let a = current("InstantAmperage") ?? current("Amperage") { line(String(format: "Corrente: %+.2f A", a/1000)) }
        if let t = n("Temperature"), t > 0, t < 10000 { line(String(format: "Temperatura: %.1f °C", t/100)) }
        if let c = n("CycleCount") { line(String(format: "Cicli: %.0f", c)) }
        if let a = n("AppleRawMaxCapacity"), let b = n("DesignCapacity"), b > 0 { line(String(format: "Capacità stimata: %.0f%%", a/b*100)) }
        if plugged, let adapter = p["AdapterDetails"] as? [String: Any], let w = adapter["Watts"] as? NSNumber { line("Alimentatore nominale: \(w) W") }
        let telemetry = p["PowerTelemetryData"] as? [String: Any] ?? [:]
        func powerValue(_ key: String) -> Double? {
            guard let number = telemetry[key] as? NSNumber else { return nil }
            let value = number.doubleValue / 1000
            return value.isFinite && (0...1000).contains(value) ? value : nil
        }
        let nominal = ((p["AdapterDetails"] as? [String: Any])?["Watts"] as? NSNumber)?.doubleValue
        var reading = PowerSnapshot(connected: connected,
                                    input: plugged ? powerValue("SystemPowerIn") : nil,
                                    load: powerValue("SystemLoad"), battery: watts,
                                    nominal: plugged && (nominal ?? 0) > 0 ? nominal : nil,
                                    percent: percent)
        reading.classify(charging: charging, full: (p["FullyCharged"] as? NSNumber)?.boolValue,
                         previous: model.reading)
        model.reading = reading
        let symbol = reading.state == .charging ? "battery.100.bolt" :
            (percent ?? 0) >= 88 ? "battery.100" : (percent ?? 0) >= 63 ? "battery.75" :
            (percent ?? 0) >= 38 ? "battery.50" : (percent ?? 0) >= 13 ? "battery.25" : "battery.0"
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Batteria")
        item.button?.imagePosition = .imageLeft
        item.button?.title = " \(pct)"
        item.button?.toolTip = "Watt · \(reading.state.rawValue)"
        model.energy.sample(connected: connected)
        model.details = details
        model.loginEnabled = SMAppService.mainApp.status == .enabled
    }
    func scanDevices() {
        guard !scanning else { return }
        scanning = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let devices = DeviceScanner.scan()
            DispatchQueue.main.async {
                self?.model.devices = devices
                self?.model.deviceScanDone = true
                self?.scanning = false
            }
        }
    }
    @objc func togglePopover() {
        if popover.isShown { popover.performClose(nil) }
        else if let button = item.button {
            model.maxHeight = max(240, (button.window?.screen?.visibleFrame.height ?? NSScreen.main?.visibleFrame.height ?? 800) - 65)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }
    @objc func toggleLogin() {
        do { if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() } }
        catch { let alert = NSAlert(); alert.messageText = "Avvio automatico non disponibile"; alert.informativeText = error.localizedDescription; alert.runModal() }
        refresh()
    }
    @objc func quitApp() { NSApp.terminate(nil) }
}
final class WattModel: ObservableObject {
    let energy = EnergyHistory()
    @Published var reading = PowerSnapshot()
    @Published var maxHeight: CGFloat = 700
    @Published var details: [String] = []
    @Published var loginEnabled = false
    @Published var devices: [RemoteBattery] = []
    @Published var deviceScanDone = false
}

struct RemoteBattery: Identifiable {
    var id: String
    var name: String
    var symbol: String
    var levels: [BatteryLevel]
    var charging = false
    var detail: String {
        levels.map { $0.description }.joined(separator: " · ") + (charging ? " · In ricarica" : "")
    }
}
enum DeviceScanner {
    static func run(_ executable: String, _ args: [String]) -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + 8) { if p.isRunning { p.terminate() } }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? data : nil
    }
    static func string(_ executable: String, _ args: [String]) -> String? {
        run(executable, args).flatMap { String(data: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func scan() -> [RemoteBattery] {
        var result: [RemoteBattery] = []
        let dir = Bundle.main.resourceURL!.appendingPathComponent("mobile/bin").path
        let list = dir + "/idevice_id", info = dir + "/ideviceinfo"
        var seen = Set<String>()
        for network in [false, true] {
            let ids = string(list, [network ? "-n" : "-l"]) ?? ""
            for id in ids.split(whereSeparator: { $0.isWhitespace }).map(String.init) {
                if seen.contains(id) { continue }
                let args = (network ? ["-n"] : []) + ["-u", id]
                guard let raw = run(info, args + ["-q", "com.apple.mobile.battery", "-x"]),
                      let dict = (try? PropertyListSerialization.propertyList(from: raw, options: [], format: nil)) as? [String: Any],
                      let level = dict["BatteryCurrentCapacity"] as? NSNumber else { continue }
                let name = string(info, args + ["-k", "DeviceName"]) ?? "Dispositivo Apple"
                let type = string(info, args + ["-k", "ProductType"]) ?? ""
                let charging = (dict["BatteryIsCharging"] as? NSNumber)?.boolValue ?? false
                guard let reading = BatteryLevel("", level) else { continue }
                seen.insert(id)
                result.append(RemoteBattery(id: id, name: name, symbol: type.hasPrefix("iPad") ? "ipad" : "iphone", levels: [reading], charging: charging))
            }
        }
        if let data = run("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"]),
           let root = try? JSONSerialization.jsonObject(with: data) {
            func walk(_ node: Any, _ name: String, _ connected: Bool) {
                if let dict = node as? [String: Any] {
                    var parts: [BatteryLevel] = []
                    for (key, label) in [("device_batteryLevelLeft","S"),("device_batteryLevelRight","D"),("device_batteryLevelCase","Custodia"),("device_batteryLevelMain","")] {
                        if let value = dict[key], let level = BatteryLevel(label, value) {
                            parts.append(level)
                        }
                    }
                    if connected && !parts.isEmpty && !name.isEmpty {
                        result.append(RemoteBattery(id: "bt-" + name, name: name, symbol: name.lowercased().contains("airpods") ? "airpods" : "headphones", levels: parts))
                    }
                    for (key, value) in dict {
                        if value is [String: Any] || value is [Any] {
                            walk(value, key.hasPrefix("device_") || key.hasPrefix("SP") ? name : key, key == "device_connected" ? true : key == "device_not_connected" ? false : connected)
                        }
                    }
                } else if let array = node as? [Any] { for item in array { walk(item, name, connected) } }
            }
            walk(root, "", false)
        }
        var unique = Set<String>()
        return result.filter { unique.insert($0.id).inserted }
    }
}

struct CPUReading {
    let start: UInt64
    let energy: UInt64
    let path: String
}

enum CPUProbe {
    static func read(previous: [Int32:CPUReading]) -> [Int32:CPUReading] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [:] }
        var ids = [Int32](repeating: 0, count: Int(count) + 128)
        let n = ids.withUnsafeMutableBytes { buf in
            proc_listallpids(buf.baseAddress, Int32(buf.count))
        }
        var output = [Int32:CPUReading]()
        for pid in ids.prefix(max(0, Int(n))) where pid > 0 {
            var start: UInt64 = 0, energy: UInt64 = 0
            guard watt_read(pid, &start, &energy) != 0 else { continue }
            let path: String
            if let old = previous[pid], old.start == start {
                path = old.path
            } else {
                var bytes = [CChar](repeating: 0, count: 4096)
                guard proc_pidpath(pid, &bytes, 4096) > 0 else { continue }
                let exe = String(cString: bytes)
                guard let end = exe.range(of: ".app/") else { continue }
                path = String(exe[..<end.lowerBound]) + ".app"
            }
            output[pid] = CPUReading(start: start, energy: energy, path: path)
        }
        return output
    }
    static func delta(_ old: [Int32:CPUReading], _ new: [Int32:CPUReading]) -> [String:Double] {
        var result = [String:Double]()
        for (pid, r) in new {
            guard let before = old[pid], before.start == r.start, before.path == r.path,
                  r.energy > before.energy else { continue }
            result[r.path, default: 0] += Double(r.energy - before.energy) / 3.6e12
        }
        return result
    }
}

final class EnergyHistory: ObservableObject {
    private var previous = [Int32:CPUReading]()
    private var last = Date.distantPast
    private var busy = false
    private var cable: Bool?
    private(set) var seconds = 0.0
    private var hour = [(Date, Double, [String:Double])]()
    private var session = [String:Double]()
    @Published var scopes = Array(repeating: [String:Double](), count: 3)
    @Published var sessionName = "Sessione"
    @Published var note = "Raccolta dei primi campioni…"

    func sample(connected: Bool?) {
        guard !busy, Date().timeIntervalSince(last) >= 5 else { return }
        busy = true
        let old = previous
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let current = CPUProbe.read(previous: old)
            let values = CPUProbe.delta(old, current)
            DispatchQueue.main.async { [weak self] in
                self?.record(current, values, connected)
            }
        }
    }

    private func record(_ current: [Int32:CPUReading], _ values: [String:Double], _ connected: Bool?) {
        let now = Date()
        let dt = now.timeIntervalSince(last)
        busy = false
        let reset = cable == true && connected == false
        if let connected = connected { cable = connected }
        let hasBaseline = !previous.isEmpty
        previous = current
        last = now
        if reset {
            session.removeAll()
            sessionName = "Da scollegamento"
        }
        hour.removeAll { now.timeIntervalSince($0.0) >= 3600 }
        let valid = hasBaseline && dt > 0 && dt < 20 && !current.isEmpty
        if valid {
            hour.append((now, dt, values))
            if !reset { session.merge(values, uniquingKeysWith: +) }
        }
        var total = [String:Double]()
        seconds = 0
        for (_, duration, sample) in hour {
            seconds += duration
            total.merge(sample, uniquingKeysWith: +)
        }
        let duration = seconds
        scopes = [valid ? values.mapValues { $0 * 3600 / dt } : [:],
                  duration > 0 ? total.mapValues { $0 * 3600 / duration } : [:], session]
        note = current.isEmpty ? "Contatori CPU non accessibili." :
            valid ? "Nessun consumo CPU rilevato nell’intervallo." : "Raccolta dei primi campioni…"
    }
}

@main
enum WattMain {
    @MainActor static func main() {
        #if WATT_TESTS
        if CommandLine.arguments.contains("--test-energy") {
            runTests()
            return
        }
        #endif
        let app = NSApplication.shared
        let delegate = Watt()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
