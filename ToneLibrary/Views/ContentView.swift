import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var api: Tone3000Client
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        NavigationSplitView {
            List(selection: $store.sidebarSelection) {
                Label("All Models", systemImage: "square.stack.3d.up.fill").tag("all")
                Label("Recently Added", systemImage: "clock.fill").tag("recent")
                Section("Collections") {
                    ForEach(store.collections, id: \.self) { value in
                        Label(value, systemImage: "folder.fill").tag("collection:\(value)")
                    }
                }
                Section("Labels") {
                    ForEach(store.labels, id: \.self) { value in
                        Label(value, systemImage: "tag.fill").tag("label:\(value)")
                    }
                }
            }
            .navigationTitle("Tone Library")
            .navigationSplitViewColumnWidth(min: 190, ideal: 230)
        } content: {
            VStack(spacing: 0) {
                libraryToolbar
                Divider()
                if store.filtered.isEmpty {
                    ContentUnavailableView("No Models", systemImage: "waveform", description: Text("Download from TONE3000 or import local NAM and IR files."))
                } else {
                    Table(store.filtered, selection: $store.selectedItemID, sortOrder: $store.sortOrder) {
                        TableColumn("Name", value: \.displayName) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.displayName).fontWeight(.medium)
                                Text(item.fileName).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        TableColumn("Creator", value: \.creatorSort) { Text($0.creator ?? "—") }.width(min: 100, ideal: 150)
                        TableColumn("Gear", value: \.gearSort) { Text($0.gear ?? "—") }.width(min: 90, ideal: 120)
                        TableColumn("Architecture", value: \.architectureSort) { Text($0.architecture ?? "—") }.width(105)
                        TableColumn("Collection", value: \.collectionSort) { Text($0.collection ?? "—") }.width(min: 100, ideal: 135)
                        TableColumn("Date Added", value: \.downloadedAt) { item in
                            Text(item.downloadedAt.formatted(date: .abbreviated, time: .shortened))
                                .monospacedDigit()
                        }
                        .width(min: 145, ideal: 175)
                    }
                    .contextMenu(forSelectionType: UUID.self) { ids in
                        if let id = ids.first, let item = store.item(id) {
                            Button("Reveal in Finder") { store.reveal(item) }
                            Button("Remove from Library", role: .destructive) { store.delete(item, deleteFile: false) }
                        }
                    } primaryAction: { ids in
                        if let id = ids.first, let item = store.item(id) { store.reveal(item) }
                    }
                }
            }
            .navigationTitle(store.sidebarTitle)
        } detail: {
            if let id = store.selectedItemID, let item = store.item(id) {
                ItemInspector(item: item)
            } else {
                ContentUnavailableView("Select a Model", systemImage: "slider.horizontal.3")
            }
        }
        .searchable(text: $store.searchText, placement: .toolbar, prompt: "Search library")
        .frame(minWidth: 900, minHeight: 580)
        .fileImporter(isPresented: $store.presentImporter, allowedContentTypes: [.data, .audio], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { store.importFiles(urls) }
        }
        .alert("Tone Library", isPresented: Binding(get: { api.errorMessage != nil || store.errorMessage != nil }, set: { if !$0 { api.errorMessage = nil; store.errorMessage = nil } })) {
            Button("OK", role: .cancel) { }
        } message: { Text(api.errorMessage ?? store.errorMessage ?? "Unknown error") }
    }

    private var libraryToolbar: some View {
        HStack(spacing: 10) {
            Button { openWindow(id: "browser") } label: { Label("Browse TONE3000", systemImage: "globe") }
                .buttonStyle(.borderedProminent)
            Button { store.presentImporter = true } label: { Label("Import", systemImage: "square.and.arrow.down") }
            Spacer()
            Text("\(store.filtered.count) model\(store.filtered.count == 1 ? "" : "s")").foregroundStyle(.secondary)
        }
        .padding(12)
    }
}

private struct ItemInspector: View {
    @EnvironmentObject private var store: LibraryStore
    @State var item: LibraryItem

    var body: some View {
        Form {
            Section("Model") {
                TextField("Name", text: $item.displayName)
                LabeledContent("File", value: item.fileName)
                LabeledContent("Format", value: item.format.uppercased())
                LabeledContent("Architecture", value: item.architecture ?? "Unknown")
            }
            Section("Organization") {
                TextField("Collection", text: Binding(get: { item.collection ?? "" }, set: { item.collection = $0.nilIfEmpty }))
                TextField("Labels", text: Binding(get: { item.labels.joined(separator: ", ") }, set: { item.labels = $0.csvValues }))
                TextField("Creator", text: Binding(get: { item.creator ?? "" }, set: { item.creator = $0.nilIfEmpty }))
                TextField("Gear", text: Binding(get: { item.gear ?? "" }, set: { item.gear = $0.nilIfEmpty }))
            }
            Section("Notes") { TextEditor(text: $item.notes).frame(minHeight: 130) }
            HStack {
                Button("Save") { store.update(item) }.buttonStyle(.borderedProminent)
                Button("Reveal in Finder") { store.reveal(item) }
                Spacer()
                Menu("Remove") {
                    Button("Remove from Library", role: .destructive) { store.delete(item, deleteFile: false) }
                    Button("Delete File and Record", role: .destructive) { store.delete(item, deleteFile: true) }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(item.displayName)
        .id(item.id)
    }
}

private extension String {
    var nilIfEmpty: String? { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self }
    var csvValues: [String] { split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
}
