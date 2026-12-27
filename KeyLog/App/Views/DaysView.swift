import SwiftUI

/// All saved log days, newest first. Tap a day to read it in full.
struct DaysView: View {
    @EnvironmentObject private var watcher: LogWatcher
    @State private var searchText = ""

    private var days: [LogDay] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return watcher.days }
        return watcher.days.filter { day in
            day.title.localizedCaseInsensitiveContains(query)
                || day.file.day.contains(query)
                || day.typedText.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if watcher.days.isEmpty {
                    ContentUnavailableView {
                        Label("No logs yet", systemImage: "calendar")
                    } description: {
                        Text("Logs are saved one file per day on this device. They appear here after you start typing with the KeyLog keyboard.")
                    }
                } else {
                    List {
                        Section {
                            ForEach(days) { day in
                                NavigationLink(value: day.id) {
                                    row(for: day)
                                }
                            }
                            .onDelete(perform: delete)
                        } footer: {
                            Text("Total: \(watcher.totalKeys) entries across \(watcher.days.count) \(watcher.days.count == 1 ? "day" : "days"). Logs older than \(KeyLogStore.retentionDays) days are removed automatically.")
                        }
                    }
                }
            }
            .navigationTitle("Days")
            .searchable(text: $searchText, prompt: "Search days or typed text")
            .navigationDestination(for: String.self) { dayID in
                if let day = watcher.days.first(where: { $0.id == dayID }) {
                    DayDetailView(day: day)
                } else {
                    ContentUnavailableView("Day deleted", systemImage: "trash")
                }
            }
        }
    }

    private func row(for day: LogDay) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(day.title).font(.headline)
                Spacer()
                Text("\(day.entries.count) keys")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            let preview = day.typedText.replacingOccurrences(of: "\n", with: " ⏎ ")
            Text(preview.isEmpty ? "No characters" : preview)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.vertical, 2)
    }

    private func delete(at offsets: IndexSet) {
        let targets = offsets.map { days[$0] }
        for day in targets {
            watcher.deleteDay(day.file.day)
        }
    }
}

/// Full view of one day: typed text, event log, and export.
struct DayDetailView: View {
    let day: LogDay
    @State private var mode: LogView.Mode = .events
    @State private var shareItem: ShareItem?

    var body: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $mode) {
                ForEach(LogView.Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)

            switch mode {
            case .events:
                List {
                    ForEach(Array(day.entries.enumerated()), id: \.offset) { index, entry in
                        HStack(spacing: 12) {
                            Text(LogFormat.timestamp(entry.t))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 92, alignment: .leading)
                            if entry.kind == .character {
                                Text(entry.key == " " ? "space" : (entry.key == "\n" ? "return" : entry.key))
                                    .font(.body.monospaced())
                                    .foregroundStyle(entry.key == " " || entry.key == "\n" ? .secondary : .primary)
                            } else {
                                Label(entry.displayLabel, systemImage: entry.systemImage)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Text("#\(index + 1)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                .listStyle(.plain)

            case .text:
                ScrollView {
                    Text(day.typedText.isEmpty ? "(no typed characters on this day)" : day.typedText)
                        .font(.body.monospaced())
                        .foregroundStyle(day.typedText.isEmpty ? .secondary : .primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
            }
        }
        .navigationTitle(day.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        shareItem = ShareItem(text: day.file.readText())
                    } label: {
                        Label("Share Raw Log File", systemImage: "doc.text")
                    }
                    Button {
                        shareItem = ShareItem(text: day.typedText)
                    } label: {
                        Label("Share Typed Text", systemImage: "text.alignleft")
                    }
                    .disabled(day.typedText.isEmpty)
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
            }
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: [item.text])
        }
    }
}

/// Wrapper so a String can drive `.sheet(item:)`. (Strings are not Identifiable.)
struct ShareItem: Identifiable {
    let id = UUID()
    let text: String
}

/// UIActivityViewController for sharing text files.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) { }
}

#Preview {
    DaysView().environmentObject(LogWatcher())
}
