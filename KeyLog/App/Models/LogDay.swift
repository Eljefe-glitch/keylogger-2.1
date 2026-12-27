import SwiftUI

/// View model for one day's log file.
struct LogDay: Identifiable, Equatable {
    let file: KeyLogFile
    let entries: [KeyLogEntry]

    var id: String { file.day }

    /// Localised title such as "Today", "Yesterday" or "Sat 27 Dec 2026".
    var title: String {
        guard let date = LogDay.date(fromDayString: file.day) else { return file.day }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.setLocalizedDateFormatFromTemplate("EEE d MMM yyyy")
        return formatter.string(from: date)
    }

    var typedText: String {
        entries.filter { $0.kind == .character }.map(\.key).joined()
    }

    private static func date(fromDayString day: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: day)
    }

    /// Loads all days, newest first.
    static func loadAll() -> [LogDay] {
        KeyLogStore.files().map { LogDay(file: $0, entries: $0.readEntries()) }
    }
}

/// Formatters shared by the views.
enum LogFormat {
    /// "14:05:09.120" — local time with milliseconds.
    static func timestamp(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        let millis = Int((date.timeIntervalSince1970.truncatingRemainder(dividingBy: 1)) * 1000)
        return String(format: "%02d:%02d:%02d.%03d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0, abs(millis))
    }
}

/// Represents a non-character entry in the per-event list.
extension KeyLogEntry {
    /// Human readable label for the event list.
    var displayLabel: String {
        switch kind {
        case .character:
            switch key {
            case " ": return "space"
            case "\n": return "return"
            default: return key
            }
        case .backspace: return key.isEmpty ? "delete" : "delete “\(key)”"
        case .deleteWord: return "delete word “\(key)”"
        case .shift: return key == "caps lock" ? "caps lock" : "shift \(key)"
        case .modifier: return key
        case .field: return key.isEmpty ? "field (empty)" : "field: …\(key)"
        }
    }

    var systemImage: String {
        switch kind {
        case .character: return "character"
        case .backspace: return "delete.left"
        case .deleteWord: return "delete.left.fill"
        case .shift: return "shift"
        case .modifier: return "square.grid.3x3"
        case .field: return "text.cursor"
        }
    }
}
