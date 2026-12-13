import Foundation

/// All recordings on disk, newest first.
@MainActor
final class RecordingLibrary: ObservableObject {
    @Published private(set) var items: [RecordingItem] = []

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    func load() {
        try? AppPaths.ensure(AppPaths.recordings)
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: AppPaths.recordings, includingPropertiesForKeys: nil
        )) ?? []
        var loaded: [RecordingItem] = []
        for folder in folders {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("meta.json")),
                  var item = try? decoder.decode(RecordingItem.self, from: data)
            else { continue }
            // Work interrupted by a quit or crash goes back to the step before it.
            switch item.status {
            case .recording, .transcribing: item.status = item.hasTranscript ? .transcribed : .recorded
            case .summarizing: item.status = .transcribed
            default: break
            }
            loaded.append(item)
        }
        items = loaded.sorted { $0.createdAt > $1.createdAt }
    }

    func item(_ id: String) -> RecordingItem? { items.first { $0.id == id } }

    func upsert(_ item: RecordingItem) {
        if let i = items.firstIndex(where: { $0.id == item.id }) {
            items[i] = item
        } else {
            items.insert(item, at: 0)
        }
        save(item)
    }

    func update(_ id: String, _ change: (inout RecordingItem) -> Void) {
        guard var item = item(id) else { return }
        change(&item)
        upsert(item)
    }

    func delete(_ id: String) {
        guard let item = item(id) else { return }
        try? FileManager.default.trashItem(at: item.folder, resultingItemURL: nil)
        items.removeAll { $0.id == id }
    }

    private func save(_ item: RecordingItem) {
        do {
            try AppPaths.ensure(item.folder)
            try encoder.encode(item).write(to: item.metaURL, options: .atomic)
        } catch {
            NSLog("Gijiroku: failed to save meta: \(error)")
        }
    }
}
