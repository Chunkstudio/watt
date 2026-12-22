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
        popover.contentSize = NSSize(width: 320, height: 480)
        popover.contentViewController = NSHostingController(rootView: WattPanel(model: model, login: { [weak self] in self?.toggleLogin() }, quit: { [weak self] in self?.quitApp() }))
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
        model.energy.sample(connected: p["ExternalConnected"] as? Bool)
        model.percent = percent
        model.power = power
        model.charging = charging
        model.status = p.isEmpty ? "Sensori non disponibili" : charging ? "In ricarica" : plugged ? "Alimentatore collegato" : "A batteria"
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
    let energy = EnergyHistory()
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
    @Published var devices: [RemoteBattery] = []
    @Published var deviceScanDone = false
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
        ScrollView {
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
            VStack(alignment: .leading, spacing: 8) {
                Text("I tuoi dispositivi").font(.headline)
                if model.devices.isEmpty {
                    Text(model.deviceScanDone ? "Nessun dispositivo raggiungibile. Associa iPhone/iPad nel Finder e collega gli AirPods." : "Ricerca dispositivi…").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(model.devices) { device in
                    HStack {
                        Image(systemName: device.symbol)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(device.name).font(.subheadline)
                            Text(device.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
            }
            Divider()
            EnergyView(history: model.energy)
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
        }.padding(18).frame(width: 350)
        }.frame(width: 350, height: min(660, (NSScreen.main?.visibleFrame.height ?? 800) - 70))
    }
}
struct RemoteBattery: Identifiable {
    var id: String
    var name: String
    var symbol: String
    var detail: String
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
                seen.insert(id)
                result.append(RemoteBattery(id: id, name: name, symbol: type.hasPrefix("iPad") ? "ipad" : "iphone", detail: "\(level.intValue)%" + (charging ? " · In ricarica" : "")))
            }
        }
        if let data = run("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"]),
           let root = try? JSONSerialization.jsonObject(with: data) {
            func walk(_ node: Any, _ name: String, _ connected: Bool) {
                if let dict = node as? [String: Any] {
                    var parts: [String] = []
                    for (key, label) in [("device_batteryLevelLeft","S"),("device_batteryLevelRight","D"),("device_batteryLevelCase","Custodia"),("device_batteryLevelMain","")] {
                        if let value = dict[key] {
                            let str = String(describing: value)
                            parts.append((label.isEmpty ? "" : label + " ") + str + (str.contains("%") ? "" : "%"))
                        }
                    }
                    if connected && !parts.isEmpty && !name.isEmpty {
                        result.append(RemoteBattery(id: "bt-" + name, name: name, symbol: name.lowercased().contains("airpods") ? "airpods" : "headphones", detail: parts.joined(separator: " · ")))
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
    private var seconds = 0.0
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
        previous = current
        last = now
        if reset {
            session.removeAll()
            sessionName = "Da scollegamento"
        }
        hour.removeAll { now.timeIntervalSince($0.0) >= 3600 }
        let valid = dt > 0 && dt < 20 && !current.isEmpty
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

struct EnergyView: View {
    @ObservedObject var history: EnergyHistory
    @State private var open = false
    @State private var scope = 0
    var body: some View {
        DisclosureGroup("Consumo CPU delle app", isExpanded: $open) {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Periodo", selection: $scope) {
                    Text("Ora").tag(0)
                    Text("60 min").tag(1)
                    Text(history.sessionName).tag(2)
                }.labelsHidden().pickerStyle(.segmented)
                let rows = history.scopes[scope].sorted { $0.value > $1.value }
                if rows.isEmpty { Text(history.note).font(.caption) }
                ForEach(rows.prefix(8), id: \.key) { row in
                    HStack {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: row.key))
                            .resizable().frame(width: 25, height: 25)
                        VStack(spacing: 3) {
                            HStack {
                                Text(URL(fileURLWithPath: row.key).deletingPathExtension().lastPathComponent).lineLimit(1)
                                Spacer()
                                Text(format(row.value)).monospacedDigit()
                            }
                            ProgressView(value: row.value / (rows.first?.value ?? 1)).tint(.blue)
                        }
                    }
                }
                Text(scope == 2 ? "Energia CPU stimata dall’avvio o dall’ultimo scollegamento rilevato." :
                     "Potenza CPU media stimata sui campioni disponibili. GPU e schermo esclusi.")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(.top, 8)
        }.font(.subheadline)
    }
    func format(_ x: Double) -> String {
        let unit = scope == 2 ? "Wh" : "W"
        if x < 0.0001 { return "<0,1 m" + unit }
        return x < 1 ? String(format: "%.1f m", x * 1000) + unit : String(format: "%.2f ", x) + unit
    }
}

if CommandLine.arguments.contains("--test-energy") {
    let a = CPUReading(start: 1, energy: 0, path: "A")
    let b = CPUReading(start: 1, energy: 3000000000, path: "A")
    let c = CPUReading(start: 2, energy: 9000000000, path: "B")
    let d = CPUProbe.delta([1:a,2:a,3:a,4:b], [1:b,2:b,3:c,4:a,5:b])
    precondition(d.count == 1 && abs((d["A"] ?? 0) * 3600 - 6) < 0.00001)
    print("Energy tests passed")
    exit(0)
}
let app = NSApplication.shared
let delegate = Watt()
app.delegate = delegate
app.run()
