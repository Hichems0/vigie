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
        ])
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
