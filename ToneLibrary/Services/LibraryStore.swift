import SwiftUI
import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
final class LibraryStore: ObservableObject {
    @Published var items: [LibraryItem] = []
    @Published var selectedItemID: UUID?
    @Published var searchText = ""
    @Published var sidebarSelection = "all"
    @Published var sortOrder = [KeyPathComparator(\LibraryItem.displayName)]
    @Published var errorMessage: String?
    @Published var presentImporter = false
    @AppStorage("libraryFolder") private var libraryFolder = ""
    private let bookmarkKey = "libraryFolderSecurityBookmark"
    private var scopedFolderURL: URL?

    var rootURL: URL {
        if let scopedFolderURL { return scopedFolderURL }
        if !libraryFolder.isEmpty { return URL(fileURLWithPath: libraryFolder, isDirectory: true) }
        return FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ToneLibrary", isDirectory: true)
    }
    var databaseURL: URL { rootURL.appendingPathComponent("library.json") }
    var collections: [String] { Array(Set(items.compactMap(\.collection))).sorted() }
    var labels: [String] { Array(Set(items.flatMap(\.labels))).sorted() }
    var sidebarTitle: String {
        if sidebarSelection == "recent" { return "Recently Added" }
        if sidebarSelection.hasPrefix("collection:") { return String(sidebarSelection.dropFirst(11)) }
        if sidebarSelection.hasPrefix("label:") { return String(sidebarSelection.dropFirst(6)) }
        return "All Models"
    }
    var filtered: [LibraryItem] {
        let calendar = Calendar.current
        let cutoff = calendar.date(byAdding: .day, value: -30, to: Date()) ?? .distantPast
        return items.filter { item in
            let matchesSidebar: Bool
            if sidebarSelection == "recent" { matchesSidebar = item.downloadedAt >= cutoff }
            else if sidebarSelection.hasPrefix("collection:") { matchesSidebar = item.collection == String(sidebarSelection.dropFirst(11)) }
            else if sidebarSelection.hasPrefix("label:") { matchesSidebar = item.labels.contains(String(sidebarSelection.dropFirst(6))) }
            else { matchesSidebar = true }
            let q = searchText.lowercased()
            let haystack = [item.displayName, item.creator ?? "", item.gear ?? "", item.labels.joined(separator: " "), item.collection ?? "", item.notes].joined(separator: " ").lowercased()
            return matchesSidebar && (q.isEmpty || haystack.contains(q))
        }.sorted(using: sortOrder)
    }

    func item(_ id: UUID) -> LibraryItem? { items.first { $0.id == id } }
    func contains(modelID: Int) -> Bool { items.contains { $0.modelID == modelID } }

    func load() {
        restoreFolderAccess()
        do {
            try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: databaseURL.path) {
                items = try JSONDecoder.iso.decode([LibraryItem].self, from: Data(contentsOf: databaseURL))
            }
        } catch {
            errorMessage = "Could not open the selected download folder: \(error.localizedDescription)"
        }
    }
    func save() { do { try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true); try JSONEncoder.pretty.encode(items).write(to: databaseURL, options: .atomic) } catch { errorMessage = error.localizedDescription } }
    func update(_ item: LibraryItem) { if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = item; save(); writeSidecar(item) } }
    func delete(_ item: LibraryItem, deleteFile: Bool) { if deleteFile { try? FileManager.default.removeItem(at: item.url); try? FileManager.default.removeItem(at: sidecarURL(for: item.url)) }; items.removeAll { $0.id == item.id }; save() }

    func addDownloaded(data: Data, suggestedName: String, model: ToneModel, tone: Tone?, collection: String?, labels: [String]) throws {
        let ext = URL(fileURLWithPath: suggestedName).pathExtension.isEmpty ? "nam" : URL(fileURLWithPath: suggestedName).pathExtension
        let baseName = sanitize("\(tone?.name ?? model.name) - \(model.name)")
        let folder = destinationFolder(gear: tone?.gear, collection: collection); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = uniqueURL(folder.appendingPathComponent(baseName).appendingPathExtension(ext)); try data.write(to: url, options: .atomic)
        let item = LibraryItem(fileName: url.lastPathComponent, filePath: url.path, displayName: tone?.name ?? model.name, toneID: tone?.id, modelID: model.id, creator: tone?.username, gear: tone?.gear, format: tone?.format ?? ext, architecture: model.architectureVersion?.display, labels: labels, collection: collection, notes: tone?.description ?? "", downloadedAt: Date(), sourceURL: model.modelURL)
        items.append(item); save(); writeSidecar(item)
    }

    func importFiles(_ urls: [URL]) {
        for source in urls {
            let access = source.startAccessingSecurityScopedResource(); defer { if access { source.stopAccessingSecurityScopedResource() } }
            do { let folder = destinationFolder(gear: "Imported", collection: nil); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); let dest = uniqueURL(folder.appendingPathComponent(source.lastPathComponent)); try FileManager.default.copyItem(at: source, to: dest); items.append(LibraryItem(fileName: dest.lastPathComponent, filePath: dest.path, displayName: source.deletingPathExtension().lastPathComponent, creator: nil, gear: "Imported", format: source.pathExtension, architecture: nil, labels: [], notes: "", downloadedAt: Date(), sourceURL: nil)) } catch { print(error) }
        }; save()
    }
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Download Folder"
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return }

        stopFolderAccess()
        do {
            let bookmark = try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
            libraryFolder = url.path
            scopedFolderURL = url
            _ = url.startAccessingSecurityScopedResource()
            items = []
            load()
        } catch {
            errorMessage = "The selected folder could not be saved: \(error.localizedDescription)"
        }
    }

    private func restoreFolderAccess() {
        guard scopedFolderURL == nil,
              let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        do {
            var stale = false
            let url = try URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            )
            if stale {
                let refreshed = try url.bookmarkData(
                    options: [.withSecurityScope],
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
                UserDefaults.standard.set(refreshed, forKey: bookmarkKey)
            }
            scopedFolderURL = url
            libraryFolder = url.path
            _ = url.startAccessingSecurityScopedResource()
        } catch {
            UserDefaults.standard.removeObject(forKey: bookmarkKey)
            scopedFolderURL = nil
        }
    }

    private func stopFolderAccess() {
        scopedFolderURL?.stopAccessingSecurityScopedResource()
        scopedFolderURL = nil
    }
    func reveal(_ item: LibraryItem) { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }

    private func destinationFolder(gear: String?, collection: String?) -> URL { var u = rootURL; if let collection, !collection.isEmpty { u.appendPathComponent(sanitize(collection), isDirectory: true) }; if let gear, !gear.isEmpty { u.appendPathComponent(sanitize(gear), isDirectory: true) }; return u }
    private func sanitize(_ text: String) -> String { text.replacingOccurrences(of: "[/\\:?%*|\"<>]", with: "-", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines) }
    private func uniqueURL(_ desired: URL) -> URL { var u = desired; var n = 2; while FileManager.default.fileExists(atPath: u.path) { u = desired.deletingPathExtension().appendingPathExtension("").deletingLastPathComponent().appendingPathComponent("\(desired.deletingPathExtension().lastPathComponent) \(n)").appendingPathExtension(desired.pathExtension); n += 1 }; return u }
    private func sidecarURL(for file: URL) -> URL { file.appendingPathExtension("tone-library.json") }
    private func writeSidecar(_ item: LibraryItem) { try? JSONEncoder.pretty.encode(item).write(to: sidecarURL(for: item.url), options: .atomic) }
}

extension JSONEncoder { static var pretty: JSONEncoder { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601; return e } }
extension JSONDecoder { static var iso: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d } }
