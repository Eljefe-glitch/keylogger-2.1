import SwiftUI

/// Root of the containing app: three tabs — read today's log, browse by day, set up the keyboard.
struct ContentView: View {
    var body: some View {
        TabView {
            LogView()
                .tabItem { Label("Log", systemImage: "keyboard") }
            DaysView()
                .tabItem { Label("Days", systemImage: "calendar") }
            SetupView()
                .tabItem { Label("Setup", systemImage: "checklist") }
        }
    }
}

#Preview {
    ContentView().environmentObject(LogWatcher())
}
