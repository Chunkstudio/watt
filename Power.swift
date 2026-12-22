import Foundation

enum PowerState: String {
    case unavailable = "Sensori non disponibili"
    case connected = "Collegato"
    case battery = "A batteria"
    case charging = "In ricarica"
    case deficit = "In scarica"
    case paused = "In pausa"
    case full = "Carica completa"
}

// Keep readings independent: battery terminal power and system telemetry
// can be sampled at different times and include different losses.
struct PowerSnapshot {
    var connected: Bool?
    var input: Double?
    var load: Double?
    var battery: Double?
    var nominal: Double?
    var percent: Double?
    var state: PowerState = .unavailable
    var steadySamples = 0
    var deficitSamples = 0

    mutating func classify(charging: Bool?, full: Bool?, previous: PowerSnapshot) {
        steadySamples = 0
        deficitSamples = 0
        guard let connected else { state = .unavailable; return }
        guard connected else { state = .battery; return }
        guard let battery else { state = .connected; return }
        if battery < -0.5 {
            deficitSamples = min(previous.deficitSamples + 1, 3)
            state = .deficit
        } else if battery > 0.5 || charging == true && battery > 0 {
            state = .charging
        } else if full == true {
            state = .full
        } else if charging == false {
            steadySamples = min(previous.steadySamples + 1, 3)
            state = steadySamples == 3 ? .paused : .connected
        } else {
            state = .connected
        }
    }

    var mainPower: Double? {
        guard let connected else { return nil }
        return connected ? input : load
    }

    var notice: String? {
        if state == .unavailable { return "Impossibile leggere i sensori del Mac." }
        if state == .deficit {
            return deficitSamples >= 3 && input != nil && load != nil && (input ?? 0) < (load ?? 0)
                ? "L’ingresso non copre il consumo del Mac. La batteria sta fornendo la differenza."
                : "La batteria si scarica anche con il cavo collegato."
        }
        if mainPower == nil || battery == nil || load == nil {
            return "Alcune letture della potenza non sono disponibili."
        }
        if state == .charging, let input, input > 0, let load, load >= input * 0.8 {
            return "Il Mac assorbe gran parte della potenza in ingresso."
        }
        return nil
    }
}

struct BatteryLevel: Equatable {
    let label: String
    let percent: Int
    init?(_ label: String, _ reading: Any) {
        let text = String(describing: reading).replacingOccurrences(of: "%", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(text), (0...100).contains(value) else { return nil }
        self.label = label
        percent = Int(value.rounded())
    }
    var description: String {
        (label.isEmpty ? "" : label + " ") + "\(percent)%"
    }
}
