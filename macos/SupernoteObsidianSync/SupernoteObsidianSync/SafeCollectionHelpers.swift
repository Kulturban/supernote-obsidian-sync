import Foundation

/// Safe, ID-based array lookup, mutation, and removal helpers for SwiftUI views.
/// Prevents `Index out of range` crashes during SwiftUI transaction flushes when
/// a currently bound element is deleted from an `ObservableObject` array.
enum SafeCollectionHelper {
    @discardableResult
    static func removeItem<T: Identifiable>(
        id: T.ID,
        from items: inout [T],
        selectedID: inout T.ID?
    ) -> T? {
        let removedIndex = items.firstIndex(where: { $0.id == id })
        let removedItem = removedIndex.map { items[$0] }
        items.removeAll { $0.id == id }

        if items.isEmpty {
            selectedID = nil
        } else if selectedID == nil || selectedID == id || !items.contains(where: { $0.id == selectedID }) {
            if let idx = removedIndex {
                let nextIndex = min(idx, items.count - 1)
                selectedID = items[nextIndex].id
            } else {
                selectedID = items.first?.id
            }
        }

        return removedItem
    }

    static func value<T: Identifiable, V>(
        for id: T.ID,
        in items: [T],
        keyPath: KeyPath<T, V>,
        default fallback: V
    ) -> V {
        guard let item = items.first(where: { $0.id == id }) else {
            return fallback
        }
        return item[keyPath: keyPath]
    }

    @discardableResult
    static func setValue<T: Identifiable, V>(
        _ newValue: V,
        for id: T.ID,
        in items: inout [T],
        keyPath: WritableKeyPath<T, V>
    ) -> Bool {
        guard let idx = items.firstIndex(where: { $0.id == id }) else {
            return false
        }
        items[idx][keyPath: keyPath] = newValue
        return true
    }
}

/// Pure migration helper for replacing the legacy unmodified "Task Conversion"
/// default instruction with the three inactive example prompts while preserving
/// all user-created or user-customized prompts.
enum CustomOCRPromptMigration {
    static let legacyTaskConversionInstruction =
        "If a handwritten line starts with '#', convert it into an Obsidian task checkbox line: '- [ ] #task <text>' (preserving the original task text)."

    static func isUnmodifiedLegacyTaskConversion(id: String, name: String, instruction: String) -> Bool {
        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmedID == "task-conversion" || trimmedName == "task conversion" else {
            return false
        }

        let collapsedInstruction = instruction
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .lowercased()
        let collapsedLegacy = legacyTaskConversionInstruction
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .lowercased()

        return collapsedInstruction.isEmpty || collapsedInstruction == collapsedLegacy
    }

    static func migrate<Item>(
        savedItems: [Item]?,
        legacySingleInstruction: String?,
        id: (Item) -> String,
        name: (Item) -> String,
        instruction: (Item) -> String,
        makeDefaults: () -> [Item],
        makeLegacyItem: (String) -> Item
    ) -> (items: [Item], didMigrateLegacyDefault: Bool) {
        if let existing = savedItems {
            let filtered = existing.filter { item in
                !isUnmodifiedLegacyTaskConversion(
                    id: id(item),
                    name: name(item),
                    instruction: instruction(item)
                )
            }
            let didRemoveLegacy = filtered.count < existing.count
            if didRemoveLegacy && filtered.isEmpty {
                return (makeDefaults(), true)
            }
            return (filtered, didRemoveLegacy)
        }

        var bootstrapped = makeDefaults()
        let legacy = (legacySingleInstruction ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !legacy.isEmpty {
            bootstrapped.append(makeLegacyItem(legacy))
        }
        return (bootstrapped, false)
    }
}
