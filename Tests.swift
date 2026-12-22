#if WATT_TESTS
import AppKit
import SwiftUI

@MainActor func runTests() {
    let a = CPUReading(start: 1, energy: 0, path: "A")
    let b = CPUReading(start: 1, energy: 3000000000, path: "A")
    let c = CPUReading(start: 2, energy: 9000000000, path: "B")
    let d = CPUProbe.delta([1:a,2:a,3:a,4:b], [1:b,2:b,3:c,4:a,5:b])
    precondition(d.count == 1 && abs((d["A"] ?? 0) * 3600 - 6) < 0.00001)
    print("Energy tests passed")
    var r = PowerSnapshot(connected: true, input: 120, load: 38, battery: 79, nominal: 140, percent: 64)
    r.classify(charging: true, full: false, previous: PowerSnapshot())
    precondition(r.state == .charging && r.notice == nil && r.mainPower == 120)
    var scenes = [r]
    r.load = 104
    r.battery = 13
    r.classify(charging: true, full: false, previous: r)
    precondition(r.notice != nil && r.state == .charging)
    scenes.append(r)
    r.input = 29
    r.nominal = 30
    r.load = 42
    r.battery = -14
    for _ in 0..<3 { r.classify(charging: true, full: false, previous: r) }
    precondition(r.state == .deficit && r.deficitSamples == 3 && r.notice != nil)
    scenes.append(r)
    r.input = 18
    r.nominal = 140
    r.load = 17
    r.battery = 0
    r.percent = 80
    for _ in 0..<2 { r.classify(charging: false, full: false, previous: r) }
    precondition(r.state == .connected && r.deficitSamples == 0)
    r.classify(charging: false, full: false, previous: r)
    precondition(r.state == .paused)
    scenes.append(r)
    r.classify(charging: false, full: true, previous: r)
    precondition(r.state == .full)
    r.connected = false
    r.nominal = nil
    r.input = nil
    r.battery = -27
    r.load = 26
    r.classify(charging: false, full: false, previous: r)
    precondition(r.state == .battery && r.mainPower == 26 && r.notice == nil)
    scenes.append(r)
    r = PowerSnapshot(connected: true, nominal: 140)
    r.classify(charging: nil, full: nil, previous: r)
    precondition(r.state == .connected && r.mainPower == nil && r.notice != nil)
    scenes.append(r)
    r.connected = nil
    r.classify(charging: nil, full: nil, previous: r)
    precondition(r.state == .unavailable)
    scenes.append(r)
    precondition(BatteryLevel("", "105%") == nil && BatteryLevel("", -1) == nil)
    precondition(BatteryLevel("S", "72%")?.description == "S 72%")
    print("Power and device tests passed")
    _ = NSApplication.shared
    let model = WattModel()
    model.deviceScanDone = true
    model.energy.scopes[0] = ["/Applications/Safari.app": 1.8, "/System/Library/CoreServices/Finder.app": 0.7,
                              "/Applications/Very long app name for truncation testing.app": 5.2]
    model.devices = [
        RemoteBattery(id: "1", name: "iPhone", symbol: "iphone", levels: [BatteryLevel("", 86)!]),
        RemoteBattery(id: "2", name: "iPad", symbol: "ipad", levels: [BatteryLevel("", 47)!]),
        RemoteBattery(id: "3", name: "AirPods", symbol: "airpods",
                      levels: [BatteryLevel("S", 76)!, BatteryLevel("D", 78)!, BatteryLevel("Custodia", 54)!])
    ]
    for (index, reading) in scenes.enumerated() {
        model.reading = reading
        if reading.state == .unavailable { model.devices = []; model.energy.scopes[0] = [:] }
        for scheme in [ColorScheme.light, ColorScheme.dark] {
            var view = WattPanel(model: model, login: {}, quit: {}, resize: { _ in })
            let popup = NSHostingView(rootView: view.environment(\.colorScheme, scheme))
            precondition(abs(popup.fittingSize.width - 360) < 1)
            view.measuring = true
            let host = NSHostingView(rootView: view.environment(\.colorScheme, scheme))
            let size = host.fittingSize
            print("Panel \(index) \(scheme) \(size)")
            precondition(abs(size.width - 360) < 1 && size.height > 200 && size.height < 1200)
        }
    }
    print("Panel layout tests passed")
}
#endif
