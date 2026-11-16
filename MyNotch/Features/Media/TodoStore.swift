import Defaults
import Foundation
import Observation

nonisolated struct Todo: Codable, Hashable, Identifiable, Sendable, Defaults.Serializable {
    var id = UUID()
    var text: String
    var isDone = false
}

extension Defaults.Keys {
    /// The to-do list in the Nhạc & việc tab, in the order added.
    static let todos = Key<[Todo]>("todos", default: [])
}

/// A small to-do list kept in UserDefaults; every change is saved at once.
@Observable
final class TodoStore {
    private(set) var items = Defaults[.todos]

    /// Open ones first, in the order added; done ones sink to the bottom.
    var sorted: [Todo] { items.filter { !$0.isDone } + items.filter(\.isDone) }
    var doneCount: Int { items.count(where: \.isDone) }

    func add(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        items.append(Todo(text: text))
        save()
    }

    func toggle(_ todo: Todo) {
        guard let i = items.firstIndex(where: { $0.id == todo.id }) else { return }
        items[i].isDone.toggle()
        save()
    }

    func delete(_ todo: Todo) {
        items.removeAll { $0.id == todo.id }
        save()
    }

    func clearDone() {
        items.removeAll(where: \.isDone)
        save()
    }

    private func save() { Defaults[.todos] = items }
}
