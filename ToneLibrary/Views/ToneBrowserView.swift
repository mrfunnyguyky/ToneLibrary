import SwiftUI

struct ToneBrowserView: View {
    @EnvironmentObject private var api: Tone3000Client
    @EnvironmentObject private var store: LibraryStore
    @StateObject private var downloads = DownloadQueueManager()
    @State private var query = ""
    @State private var gear = ""
    @State private var architecture = "2"
    @State private var order = "downloads-all-time"
    @State private var collection = ""
    @State private var selectedToneID: Int?

    var body: some View {
        NavigationSplitView {
            filters
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 310)
        } content: {
            results
                .navigationSplitViewColumnWidth(min: 380, ideal: 470)
        } detail: {
            detail
        }
        .frame(minWidth: 980, minHeight: 640)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                bulkDownloadMenu
                connectionButton
            }
        }
        .safeAreaInset(edge: .bottom) {
            if downloads.isActive || !downloads.jobs.isEmpty {
                DownloadQueueBar(downloads: downloads)
            }
        }
        .alert("TONE3000", isPresented: Binding(get: { api.errorMessage != nil }, set: { if !$0 { api.errorMessage = nil } })) {
            Button("OK", role: .cancel) { }
        } message: { Text(api.errorMessage ?? "Unknown error") }
        .alert("Download Queue", isPresented: Binding(get: { downloads.errorMessage != nil }, set: { if !$0 { downloads.errorMessage = nil } })) {
            Button("OK", role: .cancel) { }
        } message: { Text(downloads.errorMessage ?? "Unknown error") }
    }

    private var filters: some View {
        Form {
            Section("Search") {
                TextField("Tone, amp, creator…", text: $query).onSubmit { runSearch() }
                Button("Search") { runSearch() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!api.connected || api.busy)
            }
            Section("Filters") {
                Picker("Gear", selection: $gear) {
                    Text("All").tag(""); Text("Amp + Cab").tag("amp-cab"); Text("Amp Head").tag("amp"); Text("Cabinet").tag("cab"); Text("Pedal").tag("pedal"); Text("Outboard").tag("outboard"); Text("Spaces").tag("space"); Text("Experimental").tag("experimental")
                }
                Picker("Architecture", selection: $architecture) {
                    Text("All").tag(""); Text("A2").tag("2"); Text("A1").tag("1"); Text("Custom").tag("custom")
                }
                Picker("Sort", selection: $order) {
                    Text("Best match").tag("best-match")
                    Text("Most downloaded").tag("downloads-all-time")
                    Text("Trending").tag("trending")
                    Text("Newest").tag("newest")
                    Text("Oldest").tag("oldest")
                }
                .onChange(of: order) { _, _ in
                    guard api.connected else { return }
                    runSearch()
                }
            }
            Section("Save Downloads To") {
                Text(store.rootURL.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
                Button("Choose Download Folder…") {
                    store.chooseFolder()
                }
            }
            Section("Organization") {
                TextField("Collection", text: $collection)
            }
            Section("Bulk Downloads") {
                Button {
                    startDownloadAll()
                } label: {
                    Label("Download All Results", systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canDownloadAll)

                Text("Downloads every model matching the current search and filters. Existing model IDs are skipped.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Button("Choose on TONE3000 Website") { api.connect(selectTone: true) }
                    .disabled(!api.connected)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Browse")
    }

    private var results: some View {
        Group {
            if !api.connected {
                ContentUnavailableView("Connect to TONE3000", systemImage: "person.crop.circle.badge.plus", description: Text("Authorize the app to search and download models."))
            } else if api.busy && api.searchResults.isEmpty {
                ProgressView("Searching…")
            } else if api.searchResults.isEmpty {
                ContentUnavailableView("Search TONE3000", systemImage: "magnifyingglass", description: Text("Use the filters to find NAM models and impulse responses."))
            } else {
                List(api.searchResults, selection: $selectedToneID) { tone in
                    ToneResultRow(tone: tone).tag(tone.id)
                }
                .onChange(of: selectedToneID) { _, id in
                    guard let id, let tone = api.searchResults.first(where: { $0.id == id }) else { return }
                    Task { await api.loadTone(tone, architecture: architecture.nilIfEmpty) }
                }
            }
        }
        .navigationTitle("Results")
        .overlay(alignment: .bottom) {
            if api.busy && !api.searchResults.isEmpty { ProgressView().padding() }
        }
    }

    @ViewBuilder private var detail: some View {
        if let tone = api.selectedTone {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 16) {
                        AsyncImage(url: tone.imageURL.flatMap { URL(string: $0) }) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Rectangle().fill(.quaternary).overlay(Image(systemName: "waveform"))
                        }
                        .frame(width: 150, height: 110)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        VStack(alignment: .leading, spacing: 7) {
                            Text(tone.name).font(.title.bold())
                            Text([tone.username, tone.gear].compactMap { $0 }.joined(separator: " • ")).foregroundStyle(.secondary)
                            HStack { metric(tone.downloadsCount, "arrow.down.circle"); metric(tone.favoritesCount, "heart") }
                        }
                    }
                    if let description = tone.description, !description.isEmpty { Text(description).textSelection(.enabled) }
                    Divider()
                    HStack {
                        Text("Available Models").font(.title2.bold())
                        Spacer()
                        Button("Download All Shown") {
                            downloads.enqueue(models: api.models, tone: tone, api: api, store: store, collection: collection.nilIfEmpty, labels: [])
                        }
                        .disabled(api.models.isEmpty || downloads.isActive)
                    }
                    if api.models.isEmpty { ContentUnavailableView("No matching models", systemImage: "waveform.slash") }
                    ForEach(api.models) { model in modelRow(model, tone: tone) }
                }
                .padding(24)
            }
            .navigationTitle(tone.name)
        } else {
            ContentUnavailableView("Select a Tone", systemImage: "waveform.path.ecg")
        }
    }

    private func modelRow(_ model: ToneModel, tone: Tone) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform.badge.plus").font(.title2).frame(width: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.name).fontWeight(.semibold)
                Text("Architecture: \(model.architectureVersion?.display ?? "Unknown")").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            switch downloads.status(for: model.id) {
            case .idle:
                if store.contains(modelID: model.id) {
                    Label("In Library", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                } else {
                    Button("Download") {
                        downloads.enqueue(models: [model], tone: tone, api: api, store: store, collection: collection.nilIfEmpty, labels: [])
                    }
                    .buttonStyle(.borderedProminent)
                }
            case .queued: Text("Queued").foregroundStyle(.secondary)
            case .downloading: ProgressView().controlSize(.small); Text("Downloading…").foregroundStyle(.secondary)
            case .complete: Label("Downloaded", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .skipped: Label("Skipped", systemImage: "forward.fill").foregroundStyle(.secondary)
            case .failed(let message):
                Button("Retry") { downloads.retry(modelID: model.id, api: api, store: store) }.help(message)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    private var bulkDownloadMenu: some View {
        Menu {
            Button("Download All Results") { startDownloadAll() }.disabled(!canDownloadAll)
            Button("Download Missing Only") { startDownloadAll() }.disabled(!canDownloadAll)
            Divider()
            if downloads.isPaused {
                Button("Resume Queue") { downloads.resume(api: api, store: store) }
            } else {
                Button("Pause Queue") { downloads.pause() }.disabled(!downloads.isActive)
            }
            Button("Retry Failed") { downloads.retryFailed(api: api, store: store) }.disabled(downloads.failedCount == 0 || downloads.isActive)
            Button("Cancel Queue", role: .destructive) { downloads.cancel() }.disabled(!downloads.isActive)
            Button("Clear Finished") { downloads.clearFinished() }.disabled(downloads.isActive)
        } label: {
            Label("Downloads", systemImage: downloads.isActive ? "arrow.down.circle.fill" : "arrow.down.circle")
        }
    }

    private var connectionButton: some View {
        Group {
            if api.connected {
                Menu { Button("Disconnect", role: .destructive) { api.disconnect() } } label: { Label("Connected", systemImage: "checkmark.circle.fill") }
            } else {
                Button("Connect") { api.connect() }
            }
        }
    }

    private var canDownloadAll: Bool { api.connected && !api.searchResults.isEmpty && !downloads.isActive }
    private func runSearch() { Task { await api.search(query, gear: gear.nilIfEmpty, architecture: architecture.nilIfEmpty, order: order) } }
    private func startDownloadAll() {
        downloads.downloadAll(query: query, gear: gear.nilIfEmpty, architecture: architecture.nilIfEmpty, order: order, api: api, store: store, collection: collection.nilIfEmpty, labels: [])
    }
    private func metric(_ value: Int?, _ icon: String) -> some View { Label(value.map { $0.formatted() } ?? "—", systemImage: icon).font(.caption).foregroundStyle(.secondary) }
}

private struct DownloadQueueBar: View {
    @ObservedObject var downloads: DownloadQueueManager

    var body: some View {
        VStack(spacing: 8) {
            Divider()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(downloads.statusText).fontWeight(.semibold)
                    Text(downloads.detailText).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                ProgressView(value: downloads.progress).frame(width: 210)
                Text("\(downloads.finishedCount) / \(downloads.totalCount)")
                    .font(.caption.monospacedDigit()).frame(minWidth: 70, alignment: .trailing)
                if downloads.isPaused {
                    Button("Resume") { downloads.resumeLast() }
                } else if downloads.isActive {
                    Button("Pause") { downloads.pause() }
                }
                Button("Cancel", role: .destructive) { downloads.cancel() }.disabled(!downloads.isActive)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
        .background(.bar)
    }
}

@MainActor
private final class DownloadQueueManager: ObservableObject {
    enum Status: Equatable {
        case idle, queued, downloading, complete, skipped, failed(String)
    }

    struct Job: Identifiable {
        let id: Int
        let model: ToneModel
        let tone: Tone
        let collection: String?
        let labels: [String]
        var status: Status
    }

    @Published private(set) var jobs: [Job] = []
    @Published private(set) var isActive = false
    @Published private(set) var isPaused = false
    @Published private(set) var phase = "Idle"
    @Published var errorMessage: String?

    private var worker: Task<Void, Never>?
    private weak var lastAPI: Tone3000Client?
    private weak var lastStore: LibraryStore?

    var totalCount: Int { jobs.count }
    var completeCount: Int { jobs.filter { $0.status == .complete }.count }
    var skippedCount: Int { jobs.filter { $0.status == .skipped }.count }
    var failedCount: Int { jobs.filter { if case .failed = $0.status { return true }; return false }.count }
    var finishedCount: Int { completeCount + skippedCount + failedCount }
    var progress: Double { totalCount == 0 ? 0 : Double(finishedCount) / Double(totalCount) }
    var statusText: String { isPaused ? "Downloads paused" : phase }
    var detailText: String { "\(completeCount) downloaded • \(skippedCount) skipped • \(failedCount) failed" }

    func status(for modelID: Int) -> Status { jobs.last(where: { $0.id == modelID })?.status ?? .idle }

    func downloadAll(query: String, gear: String?, architecture: String?, order: String, api: Tone3000Client, store: LibraryStore, collection: String?, labels: [String]) {
        guard !isActive else { return }
        remember(api, store)
        jobs = []
        phase = "Finding all matching models…"
        isActive = true
        isPaused = false

        worker = Task {
            do {
                let tones = try await api.searchAll(query, gear: gear, architecture: architecture, order: order)
                for (index, tone) in tones.enumerated() {
                    try Task.checkCancellation()
                    await waitWhilePaused()
                    phase = "Reading tone \(index + 1) of \(tones.count)…"
                    if index > 0 { try await Task.sleep(nanoseconds: 700_000_000) }
                    let models = try await api.listModels(toneID: tone.id, architecture: architecture)
                    append(models: models, tone: tone, store: store, collection: collection, labels: labels)
                }
                await processPending(api: api, store: store)
            } catch is CancellationError {
                phase = "Download queue cancelled"
            } catch {
                errorMessage = error.localizedDescription
                phase = "Download queue stopped"
            }
            isActive = false
        }
    }

    func enqueue(models: [ToneModel], tone: Tone, api: Tone3000Client, store: LibraryStore, collection: String?, labels: [String]) {
        remember(api, store)
        append(models: models, tone: tone, store: store, collection: collection, labels: labels)
        guard !isActive else { return }
        isActive = true
        isPaused = false
        worker = Task {
            await processPending(api: api, store: store)
            isActive = false
        }
    }

    func pause() { isPaused = true; phase = "Downloads paused" }
    func resume(api: Tone3000Client, store: LibraryStore) { remember(api, store); resumeLast() }
    func resumeLast() {
        isPaused = false
        guard !isActive, let api = lastAPI, let store = lastStore else { return }
        isActive = true
        worker = Task { await processPending(api: api, store: store); isActive = false }
    }
    func cancel() { worker?.cancel(); worker = nil; isActive = false; isPaused = false; phase = "Download queue cancelled" }

    func retry(modelID: Int, api: Tone3000Client, store: LibraryStore) {
        if let index = jobs.lastIndex(where: { $0.id == modelID }) { jobs[index].status = .queued }
        resume(api: api, store: store)
    }
    func retryFailed(api: Tone3000Client, store: LibraryStore) {
        for index in jobs.indices { if case .failed = jobs[index].status { jobs[index].status = .queued } }
        resume(api: api, store: store)
    }
    func clearFinished() {
        jobs.removeAll { job in
            switch job.status {
            case .complete, .skipped, .failed: return true
            default: return false
            }
        }
    }

    private func remember(_ api: Tone3000Client, _ store: LibraryStore) { lastAPI = api; lastStore = store }

    private func append(models: [ToneModel], tone: Tone, store: LibraryStore, collection: String?, labels: [String]) {
        var existingJobIDs = Set(jobs.map(\.id))
        for model in models where !existingJobIDs.contains(model.id) {
            let status: Status = store.contains(modelID: model.id) ? .skipped : .queued
            jobs.append(Job(id: model.id, model: model, tone: tone, collection: collection, labels: labels, status: status))
            existingJobIDs.insert(model.id)
        }
    }

    private func processPending(api: Tone3000Client, store: LibraryStore) async {
        phase = "Downloading models…"
        while true {
            if Task.isCancelled { return }
            await waitWhilePaused()
            let pending = jobs.indices.filter { jobs[$0].status == .queued }
            guard !pending.isEmpty else { phase = failedCount > 0 ? "Downloads finished with errors" : "Downloads complete"; return }
            let batch = Array(pending.prefix(3))
            for index in batch { jobs[index].status = .downloading }

            let requests = batch.map { index in (index, jobs[index]) }
            let results = await withTaskGroup(of: DownloadResult.self, returning: [DownloadResult].self) { group in
                for (index, job) in requests {
                    group.addTask {
                        do {
                            let (data, name) = try await api.download(job.model)
                            return .success(index: index, data: data, name: name)
                        } catch {
                            return .failure(index: index, message: error.localizedDescription)
                        }
                    }
                }
                var values: [DownloadResult] = []
                for await value in group { values.append(value) }
                return values
            }

            for result in results {
                switch result {
                case .success(let index, let data, let name):
                    let job = jobs[index]
                    do {
                        try store.addDownloaded(data: data, suggestedName: name, model: job.model, tone: job.tone, collection: job.collection, labels: job.labels)
                        jobs[index].status = .complete
                    } catch {
                        jobs[index].status = .failed(error.localizedDescription)
                    }
                case .failure(let index, let message):
                    jobs[index].status = .failed(message)
                }
            }
        }
    }

    private func waitWhilePaused() async {
        while isPaused && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    private enum DownloadResult {
        case success(index: Int, data: Data, name: String)
        case failure(index: Int, message: String)
    }
}

private struct ToneResultRow: View {
    let tone: Tone
    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: tone.imageURL.flatMap { URL(string: $0) }) { image in image.resizable().scaledToFill() } placeholder: { Rectangle().fill(.quaternary) }
                .frame(width: 70, height: 54).clipShape(RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 3) {
                Text(tone.name).fontWeight(.semibold).lineLimit(2)
                Text([tone.username, tone.gear].compactMap { $0 }.joined(separator: " • ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text("\(tone.modelsCount ?? 0) models • \((tone.downloadsCount ?? 0).formatted()) downloads").font(.caption2).foregroundStyle(.tertiary)
            }
        }.padding(.vertical, 4)
    }
}

private extension String {
    var nilIfEmpty: String? { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self }
    var csvValues: [String] { split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
}
