import SwiftUI

/// Today's log: a per-event list and the reconstructed typed text.
struct LogView: View {
    @EnvironmentObject private var watcher: LogWatcher
    @Environment(\.scenePhase) private var scenePhase

    @State private var mode: Mode = .events
    @State private var confirmDeleteAll = false
    @State private var copied = false
    @State private var importMessage: String?

    enum Mode: String, CaseIterable, Identifiable {
        case events = "Events"
        case text = "Text"
        var id: String { rawValue }
    }

    private var day: LogDay { watcher.today }

    var body: some View {
        NavigationStack {
            Group {
                switch mode {
                case .events: eventsList
                case .text: textPane
                }
            }
            .navigationTitle("KeyLog")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("View", selection: $mode) {
                        ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            importFromChannel()
                        } label: {
                            Label("Sync from Keyboard", systemImage: "arrow.triangle.2.circlepath")
                        }
                        Button {
                            watcher.invalidate()
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                        Button(role: .destructive) {
                            confirmDeleteAll = true
                        } label: {
                            Label("Delete All Logs", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .safeAreaInset(edge: .top) { header }
            .confirmationDialog("Delete all logs on this device?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button("Delete All Logs", role: .destructive) {
                    watcher.clearAll()
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("This removes every saved day from the app. It cannot be undone.")
            }
            .onAppear {
                importFromChannel()
                watcher.startPolling()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    importFromChannel()
                    watcher.startPolling()
                } else {
                    watcher.stopPolling()
                }
            }
        }
    }

    // MARK: - Import

    /// Auto-imports whatever the keyboard last published. If nothing has arrived
    /// and the user has never seen an import, the empty state offers the
    /// PasteButton fallback.
    private func importFromChannel() {
        let imported = watcher.importFromKeyboard()
        watcher.reload()
        if let imported {
            importMessage = imported == 0 ? "Keyboard log is empty" : "Imported \(imported) entries from the keyboard"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if importMessage != nil { importMessage = nil }
            }
        }
    }

    private func importFromPasted(_ text: String) {
        guard let entries = KeyLogTransfer.entries(fromClipboardString: text) else {
            importMessage = "That clipboard item isn't from KeyLog"
            return
        }
        let count = KeyLogStore.importSnapshot(entries)
        watcher.recordImport()
        importMessage = "Imported \(count) entries"
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 4) {
            HStack(spacing: 16) {
                stat(title: "Key presses", value: "\(day.entries.count)")
                stat(title: "Characters typed", value: "\(day.entries.filter { $0.kind == .character }.count)")
            }
            if let importMessage {
                Text(importMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func stat(title: String, value: String) -> some View {
        VStack(spacing: 0) {
            Text(value).font(.headline).monospacedDigit()
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
    }

    // MARK: - Events

    private var eventsList: some View {
        Group {
            if day.entries.isEmpty {
                emptyState(
                    title: "No keystrokes logged today",
                    message: "Switch to the KeyLog keyboard in any app and type. Then open this app again — what you typed is imported automatically.",
                    showPasteButton: true
                )
            } else {
                List {
                    ForEach(Array(day.entries.enumerated()), id: \.offset) { index, entry in
                        eventRow(index: index, entry: entry)
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private func eventRow(index: Int, entry: KeyLogEntry) -> some View {
        HStack(spacing: 12) {
            Text(LogFormat.timestamp(entry.t))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 92, alignment: .leading)

            Group {
                if entry.kind == .character {
                    Text(entry.key == " " ? "space" : (entry.key == "\n" ? "return" : entry.key))
                        .font(.body.monospaced())
                        .foregroundStyle(entry.key == " " || entry.key == "\n" ? .secondary : .primary)
                } else {
                    Label(entry.displayLabel, systemImage: entry.systemImage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)

            Spacer(minLength: 0)

            Text("#\(index + 1)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(LogFormat.timestamp(entry.t)), \(entry.displayLabel)")
    }

    // MARK: - Text

    private var textPane: some View {
        Group {
            if day.typedText.isEmpty {
                emptyState(title: "Nothing typed yet today",
                           message: "The characters you type with the KeyLog keyboard are collected here as one block of text.",
                           showPasteButton: true)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(day.typedText)
                            .font(.body.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            UIPasteboard.general.string = day.typedText
                            copied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                        } label: {
                            Label(copied ? "Copied" : "Copy Text", systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding()
                }
                .overlay(alignment: .bottomTrailing) {
                    if copied {
                        Text("Copied to clipboard")
                            .font(.caption)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(.thinMaterial, in: Capsule())
                            .padding()
                    }
                }
            }
        }
    }

    // MARK: - Empty state

    private func emptyState(title: String, message: String, showPasteButton: Bool) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: "keyboard")
        } description: {
            Text(message)
        } actions: {
            if showPasteButton {
                // Fallback: the keyboard always copies its log to the normal clipboard
                // after typing, so this button imports it without any permission prompt.
                PasteButton(payloadType: String.self) { strings in
                    if let text = strings.first { importFromPasted(text) }
                }
                .buttonBorderShape(.capsule)
                .labelStyle(.titleAndIcon)
            }
        }
    }
}

#Preview {
    LogView().environmentObject(LogWatcher())
}
