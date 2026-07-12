import SwiftUI

@main
struct ToneLibraryApp: App {
    @StateObject private var store = LibraryStore()
    @StateObject private var api = Tone3000Client()

    var body: some Scene {
        WindowGroup("Tone Library", id: "library") {
            ContentView()
                .environmentObject(store)
                .environmentObject(api)
                .task {
                    store.load()
                    await api.restoreSession()
                }
        }
        .defaultSize(width: 1180, height: 760)

        WindowGroup("Browse TONE3000", id: "browser") {
            ToneBrowserView()
                .environmentObject(store)
                .environmentObject(api)
        }
        .defaultSize(width: 1220, height: 780)

        Settings {
            SettingsView()
                .environmentObject(store)
                .environmentObject(api)
        }
    }
}
