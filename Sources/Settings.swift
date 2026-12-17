import Foundation
import SystemConfiguration

/// UserDefaults keys, shared by the engine and the SwiftUI settings (@AppStorage).
enum Keys {
    static let recipient = "recipient"
    static let cameraID = "cameraID"
    static let threshold = "motionThresholdPercent"
    static let armDelay = "armDelaySeconds"
    static let clipSeconds = "clipSeconds"
    static let sendVideo = "sendVideo"
    static let cooldown = "alertCooldownSeconds"
    static let dailyStatus = "dailyStatus"
    static let dailyStatusHour = "dailyStatusHour"
    static let powerAlerts = "powerAlerts"
    static let remoteCommands = "remoteCommands"
    static let resumeAfterRestart = "resumeAfterRestart"
    static let storageLimitMB = "storageLimitMB"
    static let armed = "armed"
    static let lastDailyStatus = "lastDailyStatus"
    static let loginItemSetUp = "loginItemSetUp"
    static let setupDone = "setupDone"
    static let setupTestOK = "setupTestOK"
    static let liveEnabled = "liveEnabled"
    static let liveToken = "liveToken"
    static let keepAwake = "keepAwake"
    static let heartbeatURL = "heartbeatURL"
    static let zones = "ignoredZones"
}

/// Areas of the image the detector must ignore (curtains, windows, screens), stored as
/// "64x36:0010…" so a mask made for another camera shape is simply not applied.
struct Zones: Equatable {
    let cols: Int
    let rows: Int
    var mask: [Bool]

    static func load() -> Zones? {
        guard let text = UserDefaults.standard.string(forKey: Keys.zones),
              let colon = text.firstIndex(of: ":")
        else { return nil }
        let dims = text[..<colon].split(separator: "x").compactMap { Int($0) }
        let bits = text[text.index(after: colon)...].map { $0 == "1" }
        guard dims.count == 2, dims[0] > 0, dims[1] > 0, bits.count == dims[0] * dims[1] else { return nil }
        return Zones(cols: dims[0], rows: dims[1], mask: bits)
    }

    static func load(cols: Int, rows: Int) -> Zones {
        if let saved = load(), saved.cols == cols, saved.rows == rows { return saved }
        return Zones(cols: cols, rows: rows, mask: [Bool](repeating: false, count: cols * rows))
    }

    func save() {
        if mask.contains(true) {
            UserDefaults.standard.set("\(cols)x\(rows):" + String(mask.map { $0 ? "1" : "0" }), forKey: Keys.zones)
        } else {
            UserDefaults.standard.removeObject(forKey: Keys.zones)
        }
    }
}

enum Settings {
    private static let d = UserDefaults.standard

    static func registerDefaults() {
        d.register(defaults: [
            Keys.recipient: "",
            Keys.cameraID: "",
            Keys.threshold: 1.0,
            Keys.armDelay: 60,
            Keys.clipSeconds: 10,
            Keys.sendVideo: true,
            Keys.cooldown: 120,
            Keys.dailyStatus: true,
            Keys.dailyStatusHour: 20,
            Keys.powerAlerts: true,
            Keys.remoteCommands: true,
            Keys.resumeAfterRestart: true,
            Keys.storageLimitMB: 2000,
            Keys.armed: false,
            Keys.liveEnabled: true,
            Keys.keepAwake: true,
            Keys.heartbeatURL: "",
        ])
    }

    static var liveEnabled: Bool { d.bool(forKey: Keys.liveEnabled) }
    static var keepAwake: Bool { d.bool(forKey: Keys.keepAwake) }
    static var heartbeatURL: URL? {
        let text = (d.string(forKey: Keys.heartbeatURL) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("https://") || text.hasPrefix("http://") else { return nil }
        return URL(string: text)
    }

    /// Secret part of the live link, created once.
    static var liveToken: String {
        if let token = d.string(forKey: Keys.liveToken), token.count >= 20 { return token }
        let alphabet = Array("abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var rng = SystemRandomNumberGenerator()
        let token = String((0..<28).map { _ in alphabet.randomElement(using: &rng)! })
        d.set(token, forKey: Keys.liveToken)
        return token
    }

    static var recipient: String { (d.string(forKey: Keys.recipient) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    static var cameraID: String { d.string(forKey: Keys.cameraID) ?? "" }
    static var threshold: Double { max(0.1, d.double(forKey: Keys.threshold)) }
    static var armDelay: Int { d.integer(forKey: Keys.armDelay) }
    static var clipSeconds: Int { min(60, max(3, d.integer(forKey: Keys.clipSeconds))) }
    static var sendVideo: Bool { d.bool(forKey: Keys.sendVideo) }
    static var cooldown: Int { d.integer(forKey: Keys.cooldown) }
    static var dailyStatus: Bool { d.bool(forKey: Keys.dailyStatus) }
    static var dailyStatusHour: Int { d.integer(forKey: Keys.dailyStatusHour) }
    static var powerAlerts: Bool { d.bool(forKey: Keys.powerAlerts) }
    static var remoteCommands: Bool { d.bool(forKey: Keys.remoteCommands) }
    static var resumeAfterRestart: Bool { d.bool(forKey: Keys.resumeAfterRestart) }
    static var storageLimitMB: Int { max(100, d.integer(forKey: Keys.storageLimitMB)) }

    static var armed: Bool {
        get { d.bool(forKey: Keys.armed) }
        set { d.set(newValue, forKey: Keys.armed) }
    }

    static var lastDailyStatus: String {
        get { d.string(forKey: Keys.lastDailyStatus) ?? "" }
        set { d.set(newValue, forKey: Keys.lastDailyStatus) }
    }

    static var computerName: String {
        (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "this Mac"
    }
}

enum Fmt {
    private static func make(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.dateFormat = format
        return f
    }
    private static let timeF = make("HH:mm:ss")
    private static let shortTimeF = make("HH:mm")
    private static let dayF = make("yyyy-MM-dd")
    private static let fileF = make("HH-mm-ss")
    private static let dateTimeF = make("d MMM, HH:mm")

    static func time(_ d: Date) -> String { timeF.string(from: d) }
    static func shortTime(_ d: Date) -> String { shortTimeF.string(from: d) }
    static func day(_ d: Date) -> String { dayF.string(from: d) }
    static func fileStamp(_ d: Date) -> String { fileF.string(from: d) }
    static func dateTime(_ d: Date) -> String { dateTimeF.string(from: d) }
}
