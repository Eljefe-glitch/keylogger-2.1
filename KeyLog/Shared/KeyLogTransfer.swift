import UIKit
import Compression

/// Moves the keyboard's log from the extension's private container to the
/// app's private container through the system pasteboard — no App Group needed.
///
/// The keyboard copies one compact text bundle:
///
///     KeyLogClipboardV1:z:<base64 of a raw DEFLATE stream of the JSON entries>
///     KeyLogClipboardV1:1:<base64 of the JSON entries>            (small logs)
///
/// Base64 keeps the clipboard value to plain URL-safe characters. The bundle is
/// self-contained (it holds the keyboard's full recent log), so importing it is
/// idempotent and a delete made on the keyboard is reflected in the app.
enum KeyLogTransfer {
    /// Marker prefix that identifies a KeyLog clipboard item.
    static let prefix = "KeyLogClipboardV1:"
    /// Logs up to this many bytes are copied uncompressed; bigger ones are deflated.
    private static let compressionThreshold = 512

    // MARK: - Encoding

    /// Full clipboard item for the given entries, or nil when there is nothing to send.
    static func clipboardString(for entries: [KeyLogEntry]) -> String? {
        guard !entries.isEmpty else { return nil }
        let payload = minifiedJSON(entries)
        if payload.count > compressionThreshold, let deflated = deflate(payload) {
            return prefix + "z:" + base64(deflated)
        }
        return prefix + "1:" + base64(payload)
    }

    // MARK: - Decoding

    /// Entries stored in a clipboard item, or nil if the text is not a KeyLog item.
    static func entries(fromClipboardString text: String) -> [KeyLogEntry]? {
        guard text.hasPrefix(prefix) else { return nil }
        let rest = text.dropFirst(prefix.count)
        guard let colon = rest.firstIndex(of: ":") else { return nil }
        let format = rest[..<colon]
        let encoded = rest[rest.index(after: colon)...]
        guard let data = base64Decode(String(encoded)) else { return nil }
        switch format {
        case "1": return decodeJSON(data)
        case "z": return inflate(data).flatMap(decodeJSON)
        default: return nil
        }
    }

    /// Reads the system pasteboard directly. In an app on iOS 16+ this shows the
    /// system paste prompt; prefer `PasteButton` or `receive()` in the UI.
    @MainActor
    static func entries(from pasteboard: UIPasteboard = .general) -> [KeyLogEntry]? {
        guard let text = pasteboard.string else { return nil }
        return entries(fromClipboardString: text)
    }

    // MARK: - Named pasteboard (the keyboard <-> app channel)

    /// Team-shared named pasteboard. Unlike `UIPasteboard.general` it never touches
    /// the user's clipboard and reading it shows no paste-permission prompt.
    /// Both targets have the same Team ID, so the keyboard can write it and the app
    /// can read it without an App Group.
    @MainActor
    static var channel: UIPasteboard? {
        UIPasteboard(name: UIPasteboard.Name("KeyLogTransfer"), create: true)
    }

    /// Keyboard side: replaces the channel contents with the full log snapshot.
    @MainActor
    static func publish(_ entries: [KeyLogEntry]) {
        guard let channel else { return }
        if let text = clipboardString(for: entries) {
            channel.string = text
        } else {
            channel.items = []
        }
    }

    /// App side: reads the latest snapshot published by the keyboard, if any.
    @MainActor
    static func receive() -> [KeyLogEntry]? {
        guard let text = channel?.string else { return nil }
        return entries(fromClipboardString: text)
    }

    /// Keyboard side, manual fallback: puts the snapshot on the *normal* clipboard
    /// so the app's Paste button can pick it up. Only done on request (long-press
    /// the globe key), because it replaces whatever the user had copied.
    @MainActor
    static func copyToGeneralPasteboard(_ entries: [KeyLogEntry]) {
        guard let text = clipboardString(for: entries) else { return }
        UIPasteboard.general.string = text
    }

    // MARK: - Control channel (app -> keyboard)

    /// A tiny request the app leaves for the keyboard on a second named pasteboard.
    enum ControlRequest: Equatable {
        case clearAll
        case deleteDay(String)   // "yyyy-MM-dd"
    }

    private static let clearCommand = "clear"
    private static let deleteDayPrefix = "deleteDay:"

    /// Second named pasteboard, used only for small requests from the app to the
    /// keyboard. One request per line.
    @MainActor
    static var control: UIPasteboard? {
        UIPasteboard(name: UIPasteboard.Name("KeyLogControl"), create: true)
    }

    /// App side: asks the keyboard to clear its whole log, and drops the published
    /// snapshot so the old entries cannot be re-imported in the meantime.
    @MainActor
    static func requestClear() {
        control?.string = clearCommand
        channel?.items = []
    }

    /// App side: asks the keyboard to drop one day from its log. Queues onto any
    /// pending requests; a pending full clear supersedes it.
    @MainActor
    static func requestDeleteDay(_ day: String) {
        let existing = control?.string ?? ""
        if existing == clearCommand {
            channel?.items = []
            return
        }
        var lines = existing.split(separator: "\n").map(String.init)
        let command = deleteDayPrefix + day
        if !lines.contains(command) { lines.append(command) }
        control?.string = lines.joined(separator: "\n")
        channel?.items = []
    }

    /// Keyboard side: takes and clears all pending requests from the app.
    @MainActor
    static func consumeControlRequests() -> [ControlRequest] {
        guard let text = control?.string, !text.isEmpty else { return [] }
        control?.items = []
        return text.split(separator: "\n").compactMap { line in
            let command = String(line)
            if command == clearCommand { return .clearAll }
            if command.hasPrefix(deleteDayPrefix) {
                return .deleteDay(String(command.dropFirst(deleteDayPrefix.count)))
            }
            return nil
        }
    }

    // MARK: - JSON

    private static func minifiedJSON(_ entries: [KeyLogEntry]) -> Data {
        let compact = entries.map { entry in
            KeyLogWire(t: entry.t.timeIntervalSince1970, k: entry.kind.rawValue, v: entry.key)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return (try? encoder.encode(compact)) ?? Data()
    }

    private static func decodeJSON(_ data: Data) -> [KeyLogEntry]? {
        guard let wire = try? JSONDecoder().decode([KeyLogWire].self, from: data) else { return nil }
        return wire.compactMap { item in
            guard let kind = KeyLogEntry.Kind(rawValue: item.k) else { return nil }
            return KeyLogEntry(t: Date(timeIntervalSince1970: item.t), kind: kind, key: item.v)
        }
    }

    // MARK: - Base64

    private static func base64(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func base64Decode(_ text: String) -> Data? {
        var standard = text
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        if standard.count % 4 != 0 { standard += String(repeating: "=", count: 4 - standard.count % 4) }
        return Data(base64Encoded: standard)
    }

    // MARK: - Compression (raw DEFLATE)

    /// Compresses `data` with raw DEFLATE. Returns nil on failure.
    static func deflate(_ data: Data) -> Data? {
        guard !data.isEmpty else { return data }
        let capacity = data.count + 64
        var output = Data(count: capacity)
        let written = output.withUnsafeMutableBytes { outBuffer -> Int in
            guard let outBase = outBuffer.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return data.withUnsafeBytes { inBuffer -> Int in
                guard let inBase = inBuffer.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_encode_buffer(outBase, capacity, inBase, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        return Data(output.prefix(written))
    }

    /// Raw DEFLATE decompression. Returns nil when the stream cannot be inflated.
    static func inflate(_ data: Data) -> Data? {
        guard !data.isEmpty else { return data }
        var capacity = max(data.count * 8, 4096)
        for _ in 0..<3 {
            var output = Data(count: capacity)
            let written = output.withUnsafeMutableBytes { outBuffer -> Int in
                guard let outBase = outBuffer.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return data.withUnsafeBytes { inBuffer -> Int in
                    guard let inBase = inBuffer.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return compression_decode_buffer(outBase, capacity, inBase, data.count, nil, COMPRESSION_ZLIB)
                }
            }
            if written == 0 { return nil }
            if written < capacity { return Data(output.prefix(written)) }
            capacity *= 4   // output may have been truncated; try a larger buffer
        }
        return nil
    }
}

/// Wire format for one entry in the clipboard item: `t` unix seconds, `k` kind, `v` value.
private struct KeyLogWire: Codable {
    let t: Double
    let k: String
    let v: String
}
