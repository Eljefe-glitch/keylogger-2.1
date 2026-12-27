import Foundation

/// One keystroke captured by the keyboard extension.
/// Stored as JSON Lines (one entry per line) in the day's log file.
struct KeyLogEntry: Codable, Equatable {
    enum Kind: String, Codable {
        case character   // a regular key (letters, digits, punctuation, space, newline)
        case backspace   // deleted a character that was not in the log (key = the deleted text, if readable)
        case deleteWord  // hold-delete shortcut; key = the word that was removed
        case shift       // user toggled shift; key is "on", "off" or "caps lock"
        case modifier    // layer switch (123 / #+= / ABC) or the globe key; key = what was pressed
        case field       // keyboard appeared or focus/cursor moved; key = text just before the cursor
    }

    let t: Date
    let kind: Kind
    let key: String

    init(t: Date = Date(), kind: Kind, key: String) {
        self.t = t
        self.kind = kind
        self.key = key
    }
}

/// One daily log file inside this process's private container.
struct KeyLogFile: Identifiable, Equatable {
    let day: String     // "2026-12-27" (device calendar)
    let url: URL

    var id: String { day }

    /// The raw log contents (one entry per line, see `KeyLogStore.decode`).
    func readText() -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    /// Parsed entries for this day.
    func readEntries() -> [KeyLogEntry] {
        KeyLogStore.decode(readText())
    }

    /// Just the typed characters, in order, as a plain string.
    func typedText() -> String {
        readEntries().filter { $0.kind == .character }.map(\.key).joined()
    }
}

/// Thread-safe, append-only, on-device keystroke log.
///
/// Each process (the app, and the keyboard extension) has its own private
/// container; no App Group is used. Keystrokes typed in the keyboard are moved
/// into the app with `KeyLogTransfer` (the clipboard). Nothing here touches
/// the network.
enum KeyLogStore {
    /// Log files older than this many days are removed when the keyboard appears.
    static let retentionDays = 30

    private static let ioLock = NSLock()
    private static let headerLine = "# KeyLog v1 – local keystroke log. Each line after this header is: unixTime<TAB>kind<TAB>key (JSON string)\n"

    // MARK: - Locations

    /// This process's private directory: Application Support/KeyLog.
    static var container: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("KeyLog", isDirectory: true)
        ensureDirectory(dir)
        return dir
    }

    static var logsDirectory: URL {
        let dir = container.appendingPathComponent("Logs", isDirectory: true)
        ensureDirectory(dir)
        return dir
    }

    // MARK: - Writing

    /// Appends one entry to today's log. Never throws; returns false if the write failed.
    @discardableResult
    static func append(_ entry: KeyLogEntry) -> Bool {
        ioLock.lock()
        defer { ioLock.unlock() }

        let dir = logsDirectory
        let url = dir.appendingPathComponent("\(dayString(for: entry.t)).log")
        let line = encodeLine(entry)

        do {
            if FileManager.default.fileExists(atPath: url.path) {
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                try handle.seekToEnd()
                if let data = line.data(using: .utf8) { try handle.write(contentsOf: data) }
            } else {
                try (headerLine + line).write(to: url, atomically: true, encoding: .utf8)
            }
            return true
        } catch {
            return false
        }
    }

    /// Removes the most recent `.character` entry, so that a backspace also removes
    /// the character from the reconstructed typed text.
    ///
    /// - Parameter matching: the character that was deleted. Pass nil to remove the
    ///   newest character entry no matter what it is (used when the host app gives
    ///   no text context, e.g. password fields).
    /// - Returns: true if an entry was removed.
    @discardableResult
    static func removeLastCharacter(matching key: String?) -> Bool {
        ioLock.lock()
        defer { ioLock.unlock() }

        let dir = logsDirectory
        let urls = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasSuffix(".log") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }   // newest day first

        for url in urls {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            var entries = decode(text)
            guard let index = entries.lastIndex(where: { $0.kind == .character && (key == nil || $0.key == key) }) else {
                continue
            }
            entries.remove(at: index)
            write(entries, to: url)
            return true
        }
        return false
    }

    // MARK: - Reading

    /// All log files, newest day first.
    static func files() -> [KeyLogFile] {
        ioLock.lock()
        defer { ioLock.unlock() }

        let dir = logsDirectory
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return urls
            .filter { $0.lastPathComponent.hasSuffix(".log") }
            .map { KeyLogFile(day: String($0.lastPathComponent.dropLast(4)), url: $0) }
            .sorted { $0.day > $1.day }
    }

    /// Every entry in this process's log, oldest day first (what the keyboard exports).
    static func allEntries() -> [KeyLogEntry] {
        files().reversed().flatMap { $0.readEntries() }
    }

    /// Parses the log format: `unixTime<TAB>kind<TAB>jsonString`, skipping the header.
    static func decode(_ text: String) -> [KeyLogEntry] {
        var entries: [KeyLogEntry] = []
        for line in text.split(whereSeparator: \.isNewline) {
            guard !line.hasPrefix("#") else { continue }
            let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3,
                  let time = Double(parts[0]),
                  let kind = KeyLogEntry.Kind(rawValue: String(parts[1])),
                  let key = decodeJSONString(String(parts[2])) else { continue }
            entries.append(KeyLogEntry(t: Date(timeIntervalSince1970: time), kind: kind, key: key))
        }
        return entries
    }

    // MARK: - Importing

    /// Replaces this process's log days with a snapshot received from the keyboard.
    ///
    /// Every day present in `entries` is rewritten from the snapshot, so characters
    /// that were later deleted on the keyboard disappear here too, and importing the
    /// same snapshot twice changes nothing. Days not in the snapshot are left alone.
    ///
    /// - Returns: the number of entries now stored for the days in the snapshot.
    @discardableResult
    static func importSnapshot(_ entries: [KeyLogEntry]) -> Int {
        ioLock.lock()
        defer { ioLock.unlock() }

        let grouped = Dictionary(grouping: entries) { dayString(for: $0.t) }
        var total = 0
        for (day, dayEntries) in grouped {
            let sorted = dayEntries.sorted { $0.t < $1.t }
            let url = logsDirectory.appendingPathComponent("\(day).log")
            write(sorted, to: url)
            total += sorted.count
        }
        return total
    }

    // MARK: - Maintenance

    /// Deletes log files older than `days` days (keeps today and the previous `days - 1`).
    static func prune(olderThanDays days: Int = KeyLogStore.retentionDays) {
        guard days > 0 else { return }
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        let cutoffDay = dayString(for: cutoff)
        for file in files() where file.day < cutoffDay {
            try? FileManager.default.removeItem(at: file.url)
        }
    }

    /// Deletes one day's log file.
    static func deleteFile(named day: String) {
        ioLock.lock()
        defer { ioLock.unlock() }
        let url = logsDirectory.appendingPathComponent("\(day).log")
        try? FileManager.default.removeItem(at: url)
    }

    /// Deletes every log file.
    static func deleteAll() {
        ioLock.lock()
        defer { ioLock.unlock() }
        let dir = logsDirectory
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for url in urls { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: - Helpers

    /// The local calendar day of `date` as "yyyy-MM-dd".
    static func dayString(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func write(_ entries: [KeyLogEntry], to url: URL) {
        var text = headerLine
        for entry in entries { text += encodeLine(entry) }
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    @discardableResult
    private static func ensureDirectory(_ dir: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return true
        } catch {
            return false
        }
    }

    /// `unixTime<TAB>kind<TAB>"key with \"escapes\""`
    private static func encodeLine(_ entry: KeyLogEntry) -> String {
        let seconds = String(format: "%.3f", entry.t.timeIntervalSince1970)
        return "\(seconds)\t\(entry.kind.rawValue)\t\(encodeJSONString(entry.key))\n"
    }

    private static let jsonEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return encoder
    }()

    static func encodeJSONString(_ value: String) -> String {
        guard let data = try? jsonEncoder.encode(value), let text = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return text
    }

    static func decodeJSONString(_ literal: String) -> String? {
        guard let data = literal.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(String.self, from: data)
    }
}
