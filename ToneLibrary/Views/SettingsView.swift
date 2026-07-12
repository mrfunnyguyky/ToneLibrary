import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var api: Tone3000Client
    var body: some View {
        Form {
            Section("TONE3000 API") {
                HStack { if api.connected { Label("Connected", systemImage: "checkmark.circle.fill"); Button("Disconnect") { api.disconnect() } } else { Button("Connect") { api.connect() } } }
                Text("This build is configured for ToneLibrary. Authorize your TONE3000 account to search and download models.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Library") { Text(store.rootURL.path).textSelection(.enabled); Button("Choose Library Folder…") { store.chooseFolder() } }
        }.padding().frame(width: 560)
    }
}
