import AppKit
import SwiftUI

private struct Palette {
    let dark: Bool
    var mac: Color { dark ? Color(red: 0.51, green: 0.74, blue: 1) : Color(red: 0.07, green: 0.34, blue: 0.75) }
    var charge: Color { dark ? Color(red: 0.43, green: 0.90, blue: 0.67) : Color(red: 0.06, green: 0.45, blue: 0.25) }
    var alert: Color { dark ? Color(red: 1, green: 0.75, blue: 0.44) : Color(red: 0.64, green: 0.25, blue: 0) }
    var surface: Color { dark ? Color(red: 0.09, green: 0.12, blue: 0.19) : Color(red: 0.96, green: 0.97, blue: 1) }
}

private func number(_ value: Double) -> String {
    value.formatted(.number.locale(Locale(identifier: "it_IT")).precision(.fractionLength(0...1)))
}

private struct WattNumber: View {
    let value: Double?
    var large = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: large ? 7 : 4) {
            Text(value.map(number) ?? "—")
                .font(.system(size: large ? 56 : 24, weight: .semibold)).monospacedDigit()
            if value != nil { Text("W").font(.system(size: large ? 29 : 17, weight: .medium)) }
        }
        .lineLimit(1).minimumScaleFactor(0.75)
        .accessibilityElement(children: .combine)
    }
}

private struct FlowLines: View {
    let mac: Double
    let battery: Double
    let deficit: Bool
    let idle: Bool
    let colors: Palette
    var body: some View {
        Canvas { context, size in
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: size.width * x, y: size.height * y)
            }
            func width(_ power: Double) -> CGFloat { 2 + CGFloat(min(115, abs(power))) * 0.095 }
            var right = Path()
            right.move(to: point(0.75, 0.87))
            if deficit {
                right.addCurve(to: point(0.375, 0.47), control1: point(0.75, 0.36), control2: point(0.53, 0.57))
            } else {
                right.addCurve(to: point(0.506, 0.13), control1: point(0.75, 0.34), control2: point(0.506, 0.55))
            }
            let color: Color = idle ? .secondary.opacity(0.45) : deficit ? colors.alert : colors.charge
            context.stroke(right, with: .color(color), style: StrokeStyle(lineWidth: width(battery), lineCap: .round, dash: idle ? [3, 5] : []))
            var left = Path()
            left.move(to: point(0.494, 0.13))
            left.addCurve(to: point(0.25, 0.87), control1: point(0.494, 0.55), control2: point(0.25, 0.34))
            context.stroke(left, with: .color(colors.mac), style: StrokeStyle(lineWidth: width(mac), lineCap: .round))
        }.frame(height: 48).accessibilityHidden(true)
    }
}

struct PowerView: View {
    let reading: PowerSnapshot
    @Environment(\.colorScheme) private var scheme
    private var colors: Palette { Palette(dark: scheme == .dark) }
    private var batteryTitle: String {
        switch reading.state {
        case .charging: return "Alla batteria"
        case .deficit, .battery: return "Dalla batteria"
        case .paused: return "In pausa"
        case .full: return "Carica completa"
        default: return "Batteria"
        }
    }
    private var batteryColor: Color {
        switch reading.state {
        case .charging: return colors.charge
        case .deficit: return colors.alert
        default: return .secondary
        }
    }
    private func metric(_ title: String, _ symbol: String, _ value: Double?, _ color: Color) -> some View {
        VStack(spacing: 3) {
            Label(title, systemImage: symbol).font(.system(size: 12, weight: .medium))
            WattNumber(value: value)
        }
        .foregroundStyle(color).frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
    private var header: some View {
        HStack(spacing: 6) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().frame(width: 25, height: 25).clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityHidden(true)
            Text("Watt").font(.system(size: 15, weight: .semibold))
            Spacer()
            HStack(spacing: 5) {
                Text(reading.state.rawValue)
                if let level = reading.percent {
                    Image(systemName: reading.state == .charging ? "battery.100.bolt" : "battery.\(Int((level / 25).rounded()) * 25)")
                        .accessibilityHidden(true)
                    Text("\(Int(level.rounded()))%").monospacedDigit()
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(reading.state == .deficit ? colors.alert : Color.secondary)
            .accessibilityElement(children: .combine)
        }
    }
    @ViewBuilder private var distribution: some View {
        if reading.connected == true {
            if let load = reading.load, let power = reading.battery, reading.input != nil {
                FlowLines(mac: load, battery: power, deficit: reading.state == .deficit,
                          idle: reading.state != .charging && reading.state != .deficit, colors: colors)
            }
            HStack(spacing: 0) {
                metric("Consumo Mac", "laptopcomputer", reading.load, colors.mac)
                metric(batteryTitle, "battery.100", reading.battery.map { abs($0) }, batteryColor)
            }
        } else if reading.connected == false {
            HStack(spacing: 0) {
                VStack(spacing: 3) {
                    Text("Carica residua").font(.system(size: 12, weight: .medium))
                    Text(reading.percent.map { "\(Int($0.rounded()))%" } ?? "—")
                        .font(.system(size: 24, weight: .semibold)).monospacedDigit()
                }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
                metric(batteryTitle, "battery.100", reading.battery.map { max(0, -$0) }, .secondary)
            }.padding(.top, 12)
        }
    }
    var body: some View {
        VStack(spacing: 3) {
            header.padding(.bottom, 8)
            Label(reading.connected == false ? "Consumo Mac" : "Potenza in ingresso",
                  systemImage: reading.connected == false ? "laptopcomputer" : "bolt.fill")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            WattNumber(value: reading.mainPower, large: true)
            if let nominal = reading.nominal {
                Text("Alimentatore da \(number(nominal)) W").font(.system(size: 12)).foregroundStyle(.secondary)
            } else if reading.connected == false {
                Text("Alimentatore scollegato").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            distribution
            if let notice = reading.notice {
                Text(notice).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(reading.state == .deficit ? colors.alert : Color.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            }
        }
    }
}

private struct DeviceTile: View {
    let device: RemoteBattery
    let colors: Palette
    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                if device.levels.count == 1, let level = device.levels.first {
                    Circle().stroke(Color.primary.opacity(0.10), lineWidth: 3)
                    Circle().trim(from: 0, to: CGFloat(level.percent) / 100)
                        .stroke(level.percent <= 15 && !device.charging ? colors.alert : colors.charge, lineWidth: 3)
                        .rotationEffect(.degrees(-90))
                }
                Image(systemName: device.symbol).font(.system(size: 21))
            }.frame(width: 43, height: 43)
            Text(device.name).font(.system(size: 11)).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            HStack(spacing: 2) {
                if device.charging { Image(systemName: "bolt.fill").foregroundStyle(colors.charge) }
                Text(device.levels.map { $0.description }.joined(separator: " · "))
                    .font(.system(size: device.levels.count > 1 ? 11 : 13, weight: .semibold))
                    .multilineTextAlignment(.center).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .help(device.name + " · " + device.detail)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(device.name + ", " + device.detail))
    }
}

private struct EnergyView: View {
    @ObservedObject var history: EnergyHistory
    let colors: Palette
    @State private var scope = 0
    @State private var expanded = false
    private var caption: String {
        switch scope {
        case 1:
            let minutes = min(60, Int(history.seconds / 60))
            let duration = minutes == 0 ? "\(Int(history.seconds)) s" : "\(minutes) min"
            return "Media CPU su \(duration) di dati disponibili."
        case 2:
            return history.sessionName == "Sessione" ? "Energia CPU stimata dall’avvio." : "Energia CPU stimata dallo scollegamento."
        default: return "Stime CPU delle app · GPU e schermo esclusi"
        }
    }
    private func format(_ value: Double) -> String {
        let unit = scope == 2 ? "Wh" : "W"
        if value < 0.0001 { return "<0,1 m" + unit }
        let scaled = value < 1 ? value * 1000 : value
        let formatted = scaled.formatted(.number.locale(Locale(identifier: "it_IT")).precision(.fractionLength(1...2)))
        return formatted + (value < 1 ? " m" : " ") + unit
    }
    private func appRow(_ path: String, _ value: Double, _ peak: Double) -> some View {
        let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        return HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                GeometryReader { proxy in
                    Capsule().fill(Color.primary.opacity(0.10))
                    Capsule().fill(colors.mac).frame(width: proxy.size.width * CGFloat(value / peak))
                }.frame(height: 3)
            }
            Text(format(value)).font(.system(size: 12, weight: .semibold)).monospacedDigit().fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(name + ", " + format(value)))
        .help(name + " · Barra relativa all’app con il consumo CPU più alto")
    }
    var body: some View {
        let rows = history.scopes[scope].sorted { a, b in
            a.value == b.value ? a.key < b.key : a.value > b.value
        }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Consumo CPU").font(.headline)
                Spacer(minLength: 4)
                Picker("Periodo", selection: $scope) {
                    Text("Ora").tag(0)
                    Text("60 min").tag(1)
                    Text("Sessione").tag(2)
                }.labelsHidden().pickerStyle(.segmented).controlSize(.small).frame(width: 184)
            }
            if let first = rows.first, first.value > 0 {
                ForEach(rows.prefix(expanded ? 8 : 3), id: \.key) { row in
                    appRow(row.key, row.value, first.value)
                }
                if rows.count > 3 {
                    Button(expanded ? "Mostra meno" : "Mostra le prime \(min(8, rows.count)) app") { expanded.toggle() }
                        .buttonStyle(.plain).foregroundStyle(colors.mac).font(.system(size: 11, weight: .medium))
                }
                Text(caption).font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                Text(scope == 0 ? history.note : "Nessun consumo CPU registrato nel periodo.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }
}

private struct PanelHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct WattPanel: View {
    @ObservedObject var model: WattModel
    let login: () -> Void
    let quit: () -> Void
    let resize: (CGFloat) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var expanded = false
    @State private var measured: CGFloat = 615
    private var height: CGFloat { min(measured, model.maxHeight) }
    private var colors: Palette { Palette(dark: scheme == .dark) }

    private var devices: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("I tuoi dispositivi").font(.headline)
            if model.devices.isEmpty {
                Text(model.deviceScanDone ? "Nessun dispositivo raggiungibile. Associa iPhone o iPad nel Finder e collega gli AirPods." : "Ricerca dispositivi…")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                // A regular grid lets the popover measure all rows before opening.
                Grid(horizontalSpacing: 4, verticalSpacing: 12) {
                    ForEach(0..<((model.devices.count + 2) / 3), id: \.self) { row in
                        GridRow(alignment: .top) {
                            ForEach(model.devices.dropFirst(row * 3).prefix(3)) { device in
                                DeviceTile(device: device, colors: colors)
                            }
                        }
                    }
                }
            }
        }
    }

    private var settings: some View {
        HStack {
            Toggle("Avvia al login", isOn: Binding(get: { model.loginEnabled }, set: { _ in login() }))
                .toggleStyle(.switch).controlSize(.small).font(.system(size: 12))
            Spacer()
            Button(action: quit) { Image(systemName: "power").font(.system(size: 14)) }
                .buttonStyle(.borderless).help("Esci da Watt").accessibilityLabel("Esci da Watt")
        }.foregroundStyle(.secondary)
    }

    #if WATT_TESTS
    var measuring = false
    #endif
    private var content: some View {
        VStack(alignment: .leading, spacing: 11) {
            PowerView(reading: model.reading)
            Divider()
            EnergyView(history: model.energy, colors: colors)
            Divider()
            devices
            Divider()
            DisclosureGroup("Dettagli batteria", isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 7) {
                    if model.details.isEmpty { Text("Letture non disponibili.") }
                    ForEach(model.details, id: \.self) { line in
                        let fields = line.components(separatedBy: ": ")
                        HStack {
                            Text(fields.first ?? line)
                            Spacer()
                            Text(fields.dropFirst().joined(separator: ": ")).monospacedDigit()
                        }.accessibilityElement(children: .combine)
                    }
                }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 8)
            }.font(.headline)
            Divider()
            settings
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .frame(width: 360).fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        #if WATT_TESTS
        if measuring { content } else { scrollable }
        #else
        scrollable
        #endif
    }

    private var scrollable: some View {
        ScrollView(.vertical) {
            content.background(GeometryReader { proxy in
                Color.clear.preference(key: PanelHeight.self, value: proxy.size.height)
            })
        }
        .frame(width: 360, height: height)
        .background(colors.surface.opacity(opaque ? 1 : 0.92))
        .onPreferenceChange(PanelHeight.self) { size in
            if size > 0 { measured = ceil(size) }
        }
        .onChange(of: height) { newHeight in resize(newHeight) }
    }
}
