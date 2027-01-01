import Foundation

struct DesktopLabelStore {
    private static let key = "desktop-labels.v1"
    private let defaults: UserDefaults
    private(set) var labels: [String: DesktopLabel]
    private var activeIDs = Set<String>()

    init(defaults: UserDefaults) {
        self.defaults = defaults
        struct Legacy: Decodable {
            let labels: [String: DesktopLabel]
        }
        let decoder = JSONDecoder()
        if let data = defaults.data(forKey: Self.key) {
            labels = (try? decoder.decode([String: DesktopLabel].self, from: data)) ?? [:]
        } else if let data = defaults.data(forKey: "desktop-spaces.v1"), let legacy = try? decoder.decode(Legacy.self, from: data) {
            labels = legacy.labels
            save()
        } else {
            labels = [:]
        }
    }

    mutating func update(_ ids: [String]) {
        let live = Set(ids)
        guard !live.isEmpty, live != activeIDs else { return }
        activeIDs = live
        for id in live where labels[id] == nil {
            labels[id] = DesktopLabel()
        }
    }

    mutating func rename(_ id: String, to input: String) {
        let name = String(input.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        guard activeIDs.contains(id), labels[id]?.name != name else { return }
        labels[id]?.name = name
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(labels) {
            defaults.set(data, forKey: Self.key)
        }
    }
}
