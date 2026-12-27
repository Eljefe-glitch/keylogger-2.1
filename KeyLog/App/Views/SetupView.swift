import SwiftUI

/// Step-by-step instructions for enabling the keyboard, plus a live health check.
struct SetupView: View {
    @EnvironmentObject private var watcher: LogWatcher

    var body: some View {
        NavigationStack {
            List {
                Section("1. Add the keyboard") {
                    step(1, "Open **Settings › General › Keyboard › Keyboards › Add New Keyboard…**")
                    step(2, "Choose **KeyLog** under *Third-Party Keyboards*.")
                    step(3, "Tap **KeyLog** in the list and turn on **Allow Full Access** — needed so it may pass what you type to this app.")
                }

                Section("2. Switch to it") {
                    step(1, "In any app, tap a text field so the keyboard appears.")
                    step(2, "Hold the **globe** key and pick **KeyLog** (or tap the globe until it appears).")
                    step(3, "Type normally. Every key press is saved on this iPhone only.")
                }

                Section("3. Read your log") {
                    step(1, "Finish typing, then open the **KeyLog** app.")
                    step(2, "What you typed is imported into the **Log** tab automatically — no App Group or buttons needed.")
                    step(3, "If nothing arrives, open the **Log** tab's ⋯ menu and tap **Sync from Keyboard**, or tap the **Paste** button on the empty Log tab.")
                }

                Section("Health check") {
                    checkRow(title: "Keystrokes received from the keyboard",
                             ok: watcher.totalKeys > 0,
                             okText: "\(watcher.totalKeys) entries stored",
                             failText: "Nothing received yet",
                             failHint: "Switch to the KeyLog keyboard, type a few characters, then come back to this app. Full Access must be on for the keyboard.")
                    if let last = watcher.snapshot.lastImport {
                        LabeledContent("Last import") {
                            Text(last.formatted(date: .omitted, time: .standard))
                                .foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("Today") {
                        Text("\(watcher.today.entries.count) entries").foregroundStyle(.secondary)
                    }
                }

                Section("How it works") {
                    LabeledContent("Typing stays on device") {
                        Text("Private app storage").foregroundStyle(.secondary)
                    }
                    LabeledContent("Keyboard → app") {
                        Text("Shared pasteboard, no App Group").foregroundStyle(.secondary)
                    }
                    LabeledContent("Retention") {
                        Text("\(KeyLogStore.retentionDays) days").foregroundStyle(.secondary)
                    }
                    LabeledContent("Network") {
                        Text("None").foregroundStyle(.secondary)
                    }
                }

                Section {
                    Button {
                        watcher.importFromKeyboard()
                        watcher.invalidate()
                    } label: {
                        Label("Sync from Keyboard Now", systemImage: "arrow.triangle.2.circlepath")
                    }
                } footer: {
                    Text("Everything stays on this iPhone. The keyboard never sends data anywhere. Because the keyboard extension and this app have separate storage, recent keystrokes are handed over through a private, app-owned pasteboard shared by the two; your normal clipboard is left alone.")
                }
            }
            .navigationTitle("Setup")
            .onAppear {
                watcher.importFromKeyboard()
                watcher.reload()
            }
        }
    }

    // MARK: - Components

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.caption.bold())
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.accentColor.opacity(0.15)))
                .foregroundStyle(Color.accentColor)
            Text(.init(text))
        }
    }

    private func checkRow(title: String, ok: Bool, okText: String, failText: String, failHint: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(ok ? .green : .red)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline)
                    Text(ok ? okText : failText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if !ok, let failHint {
                Text(failHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 30)
            }
        }
    }
}

#Preview {
    SetupView().environmentObject(LogWatcher())
}
