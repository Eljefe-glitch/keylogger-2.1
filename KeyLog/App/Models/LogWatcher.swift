import SwiftUI
import Combine

/// Observable snapshot of the app's log directory, plus the bridge that pulls
/// new keystrokes from the keyboard (via the team-shared named pasteboard).
///
/// The keyboard extension is a separate process: every time the app comes to the
/// foreground it imports the keyboard's latest snapshot, then the views read
/// from the app's own files.
@MainActor
final class LogWatcher: ObservableObject {
    struct Snapshot: Equatable {
        var days: [LogDay]
        /// When the keyboard's snapshot was last imported into the app.
        var lastImport: Date?
    }

    @Published private(set) var snapshot = Snapshot(days: [], lastImport: nil)

    private var timer: Timer?
    private var lastSignature = ""
    private var lastImportedText: String?

    init() {
        reload()
    }

    /// Reloads from disk if anything changed since the last load.
    func reload() {
        let files = KeyLogStore.files()
        let signature = files
            .map { file -> String in
                let values = try? file.url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let size = values?.fileSize ?? 0
                let modified = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
                return "\(file.day):\(size):\(modified)"
            }
            .joined(separator: "|")

        guard signature != lastSignature else { return }
        lastSignature = signature
        let days = files.map { LogDay(file: $0, entries: $0.readEntries()) }
        snapshot = Snapshot(days: days, lastImport: snapshot.lastImport)
    }

    /// Pulls the keyboard's latest log snapshot from the named pasteboard and
    /// merges it into the app's files. Safe to call often; an unchanged snapshot
    /// costs one string compare.
    ///
    /// - Returns: entries imported, or nil when the channel is empty.
    @discardableResult
    func importFromKeyboard() -> Int? {
        guard let text = KeyLogTransfer.channel?.string, !text.isEmpty else { return nil }
        guard text != lastImportedText else { return nil }
        guard let entries = KeyLogTransfer.entries(fromClipboardString: text) else { return nil }
        lastImportedText = text
        KeyLogStore.importSnapshot(entries)
        snapshot.lastImport = Date()
        invalidate()
        return entries.count
    }

    func startPolling() {
        stopPolling()
        let timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.importFromKeyboard()
                self?.reload()
            }
        }
        self.timer = timer
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    /// Forces a full reload (used after delete-all or an import).
    func invalidate() {
        lastSignature = ""
        reload()
    }

    /// Records that the user imported a snapshot by hand (PasteButton path).
    func recordImport() {
        snapshot.lastImport = Date()
        invalidate()
    }

    /// Clears the app's logs AND asks the keyboard to clear its own copy on its
    /// next publish, so deleted entries do not come straight back on the next sync.
    func clearAll() {
        KeyLogStore.deleteAll()
        KeyLogTransfer.requestClear()
        lastImportedText = nil
        snapshot.lastImport = nil
        invalidate()
    }

    /// Deletes one day in the app AND asks the keyboard to drop it too, so the
    /// next sync does not bring it back.
    func deleteDay(_ day: String) {
        KeyLogStore.deleteFile(named: day)
        KeyLogTransfer.requestDeleteDay(day)
        // The keyboard's published snapshot still contains the day until it republishes.
        lastImportedText = KeyLogTransfer.channel?.string
        invalidate()
    }

    var days: [LogDay] { snapshot.days }
    var totalKeys: Int { snapshot.days.reduce(0) { $0 + $1.entries.count } }

    /// Today's day, or an empty placeholder so the Log tab always has something to show.
    var today: LogDay {
        let dayString = KeyLogStore.dayString(for: Date())
        if let existing = snapshot.days.first(where: { $0.file.day == dayString }) { return existing }
        return LogDay(file: KeyLogFile(day: dayString, url: KeyLogStore.logsDirectory.appendingPathComponent("\(dayString).log")), entries: [])
    }
}
