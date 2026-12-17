import Foundation
import SQLite3

/// Watches the Messages database for one-word commands sent from the alert recipient
/// (for example "photo" typed on the iPhone). Needs Full Disk Access to read chat.db.
final class CommandListener {
    enum Access: Equatable { case ok, needsFullDiskAccess, disabled, noRecipient }

    static let commands: Set<String> = ["status", "photo", "video", "live", "arm", "disarm", "help"]

    var onCommand: ((String) -> Void)?
    var onAccess: ((Access) -> Void)?

    private let dbPath = NSHomeDirectory() + "/Library/Messages/chat.db"
    private let queue = DispatchQueue(label: "app.vigie.commands")
    private var timer: DispatchSourceTimer?
    private var lastRowID: Int64 = -1
    private var lastAccess: Access?
    private var recent: [String: Date] = [:]

    func start() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 4)
        t.setEventHandler { [weak self] in self?.poll() }
        t.resume()
        timer = t
    }

    /// Ask for a fresh check now (after settings changed).
    func refresh() {
        queue.async { self.poll() }
    }

    private func report(_ access: Access) {
        guard access != lastAccess else { return }
        lastAccess = access
        onAccess?(access)
    }

    private func poll() {
        guard Settings.remoteCommands else {
            lastRowID = -1
            report(.disabled)
            return
        }
        let recipient = Settings.recipient
        guard !recipient.isEmpty else {
            report(.noRecipient)
            return
        }
        var db: OpaquePointer?
        guard sqlite3_open_v2("file:\(dbPath)?mode=ro", &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            sqlite3_close(db)
            report(.needsFullDiskAccess)
            return
        }
        defer { sqlite3_close(db) }

        if lastRowID < 0 {
            // First successful read: only commands sent from now on count.
            guard let max = Self.maxRowID(db) else {
                report(.needsFullDiskAccess)
                return
            }
            lastRowID = max
            report(.ok)
            return
        }

        let sql = """
            SELECT m.ROWID, m.text, m.attributedBody, IFNULL(h.id, '')
            FROM message m LEFT JOIN handle h ON m.handle_id = h.ROWID
            WHERE m.ROWID > ? ORDER BY m.ROWID LIMIT 200
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            sqlite3_finalize(stmt)
            report(.needsFullDiskAccess)
            return
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, lastRowID)

        var found: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            lastRowID = max(lastRowID, sqlite3_column_int64(stmt, 0))
            let handle = sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? ""
            guard Self.sameContact(handle, recipient) else { continue }
            var body = sqlite3_column_text(stmt, 1).map { String(cString: $0) }
            if body == nil || body?.isEmpty == true, let blob = sqlite3_column_blob(stmt, 2) {
                let data = Data(bytes: blob, count: Int(sqlite3_column_bytes(stmt, 2)))
                body = Self.decodeAttributedBody(data)
            }
            if let body, let command = Self.command(in: body) { found.append(command) }
        }
        report(.ok)

        let now = Date()
        for command in found {
            // The same message can show up twice (sent copy + received copy when texting yourself).
            if let last = recent[command], now.timeIntervalSince(last) < 15 { continue }
            recent[command] = now
            onCommand?(command)
        }
    }

    private static func maxRowID(_ db: OpaquePointer?) -> Int64? {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT IFNULL(MAX(ROWID), 0) FROM message", -1, &stmt, nil) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW
        else { return nil }
        return sqlite3_column_int64(stmt, 0)
    }

    static func command(in text: String) -> String? {
        var word = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if word == "?" { return "help" }
        if word.hasPrefix("/") { word.removeFirst() }
        word = word.trimmingCharacters(in: CharacterSet(charactersIn: ".!? "))
        return commands.contains(word) ? word : nil
    }

    /// Phone numbers match on their last 9 digits (+33 6 12 34 56 78 == 0612345678); emails exactly.
    static func sameContact(_ a: String, _ b: String) -> Bool {
        if a.contains("@") || b.contains("@") {
            return a.lowercased() == b.lowercased()
        }
        let da = a.filter(\.isNumber), db = b.filter(\.isNumber)
        guard da.count >= 6, db.count >= 6 else { return false }
        return da.suffix(9) == db.suffix(9)
    }

    /// Newer macOS versions store the message text only inside `attributedBody`
    /// (an archived NSAttributedString). The plain string follows the "NSString" marker.
    static func decodeAttributedBody(_ data: Data) -> String? {
        let bytes = [UInt8](data)
        let marker = Array("NSString".utf8)
        guard bytes.count > marker.count + 6 else { return nil }
        var start: Int?
        for i in 0...(bytes.count - marker.count) where bytes[i..<i + marker.count].elementsEqual(marker) {
            start = i + marker.count
            break
        }
        guard var i = start else { return nil }
        // Skip the class version and type tags up to the '+' that introduces the string bytes.
        while i < bytes.count, bytes[i] != 0x2B { i += 1 }
        i += 1
        guard i < bytes.count else { return nil }
        var length = Int(bytes[i])
        i += 1
        if length == 0x81 {
            guard i + 2 <= bytes.count else { return nil }
            length = Int(bytes[i]) | Int(bytes[i + 1]) << 8
            i += 2
        } else if length == 0x82 {
            guard i + 4 <= bytes.count else { return nil }
            length = Int(bytes[i]) | Int(bytes[i + 1]) << 8 | Int(bytes[i + 2]) << 16 | Int(bytes[i + 3]) << 24
            i += 4
        }
        guard length >= 0, i + length <= bytes.count else { return nil }
        return String(bytes: bytes[i..<i + length], encoding: .utf8)
    }
}
