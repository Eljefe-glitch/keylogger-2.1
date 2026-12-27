import SwiftUI

@main
struct KeyLogApp: App {
    @StateObject private var watcher = LogWatcher()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(watcher)
        }
    }
}
