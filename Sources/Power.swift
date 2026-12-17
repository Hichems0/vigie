import Foundation
import IOKit.ps

struct PowerState {
    let hasBattery: Bool
    let onAC: Bool
    let percent: Int?

    var description: String {
        guard hasBattery else { return "Mains power." }
        let pct = percent.map { "\($0)%" } ?? "unknown"
        return onAC ? "On power adapter, battery \(pct)." : "ON BATTERY, \(pct) left."
    }

    static func current() -> PowerState {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else {
            return PowerState(hasBattery: false, onAC: true, percent: nil)
        }
        let providing = IOPSGetProvidingPowerSourceType(blob)?.takeUnretainedValue() as String?
        let sources = (IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]) ?? []
        var percent: Int?
        var hasBattery = false
        for source in sources {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType
            else { continue }
            hasBattery = true
            if let cur = desc[kIOPSCurrentCapacityKey] as? Int, let max = desc[kIOPSMaxCapacityKey] as? Int, max > 0 {
                percent = Int((Double(cur) / Double(max) * 100).rounded())
            }
        }
        return PowerState(hasBattery: hasBattery, onAC: providing != "Battery Power", percent: percent)
    }
}
