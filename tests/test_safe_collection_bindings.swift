import Foundation

private struct SampleItem: Identifiable, Equatable {
    let id: String
    var name: String
    var enabled: Bool
}

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAILED: \(message)\n", stderr)
        exit(1)
    }
}

private func runSafeCollectionBindingTests() {
    var items = [
        SampleItem(id: "a", name: "First", enabled: true),
        SampleItem(id: "b", name: "Middle", enabled: false),
        SampleItem(id: "c", name: "Last", enabled: true),
    ]
    var selectedID: String? = "b"

    // 1. Delete middle item -> selects next item at same index ("c")
    let removedMiddle = SafeCollectionHelper.removeItem(id: "b", from: &items, selectedID: &selectedID)
    expect(removedMiddle?.id == "b", "Removed item should be 'b'")
    expect(selectedID == "c", "Deleting middle item selects next item 'c'")

    // 2. Stale binding reads/writes for deleted ID "b" must NOT crash and must return fallbacks
    let staleEnabled = SafeCollectionHelper.value(for: "b", in: items, keyPath: \.enabled, default: false)
    let staleName = SafeCollectionHelper.value(for: "b", in: items, keyPath: \.name, default: "")
    let didMutateStale = SafeCollectionHelper.setValue("Updated", for: "b", in: &items, keyPath: \.name)
    expect(!staleEnabled, "Stale enabled read falls back safely to false")
    expect(staleName == "", "Stale name read falls back safely to empty string")
    expect(!didMutateStale, "Stale write returns false without touching remaining items")

    // 3. Delete last item ("c") -> selects previous item ("a")
    let removedLast = SafeCollectionHelper.removeItem(id: "c", from: &items, selectedID: &selectedID)
    expect(removedLast?.id == "c", "Removed item should be 'c'")
    expect(selectedID == "a", "Deleting last item selects remaining 'a'")

    // 4. Delete the only remaining item ("a") -> selection becomes nil
    let removedOnly = SafeCollectionHelper.removeItem(id: "a", from: &items, selectedID: &selectedID)
    expect(removedOnly?.id == "a", "Removed item should be 'a'")
    expect(items.isEmpty, "Items should now be empty")
    expect(selectedID == nil, "Selection becomes nil after deleting only item")

    // 5. Deleting first item when selectedID was nil (fallback-to-first selection case)
    var list2 = [
        SampleItem(id: "x", name: "X", enabled: true),
        SampleItem(id: "y", name: "Y", enabled: false),
    ]
    var nilSelected: String? = nil
    _ = SafeCollectionHelper.removeItem(id: "x", from: &list2, selectedID: &nilSelected)
    expect(nilSelected == "y", "Deleting first item updates nil selection to new first 'y'")

    // 6. Valid ID read/write succeeds
    expect(SafeCollectionHelper.setValue(true, for: "y", in: &list2, keyPath: \.enabled), "Valid write succeeds")
    expect(SafeCollectionHelper.value(for: "y", in: list2, keyPath: \.enabled, default: false), "Valid read reflects updated value")

    // 7. CustomOCRPromptMigration tests
    struct TestPrompt: Equatable {
        let id: String
        let name: String
        let enabled: Bool
        let instruction: String
    }

    let makeDefaults: () -> [TestPrompt] = {
        [
            TestPrompt(id: "example-meeting-action-items", name: "Meeting & Action Items", enabled: false, instruction: "M"),
            TestPrompt(id: "example-study-lecture-notes", name: "Study & Lecture Notes", enabled: false, instruction: "S"),
            TestPrompt(id: "example-light-cleanup", name: "Light Cleanup", enabled: false, instruction: "L"),
        ]
    }
    let migrate: ([TestPrompt]?, String?) -> (items: [TestPrompt], didMigrateLegacyDefault: Bool) = { saved, legacy in
        CustomOCRPromptMigration.migrate(
            savedItems: saved,
            legacySingleInstruction: legacy,
            id: { $0.id },
            name: { $0.name },
            instruction: { $0.instruction },
            makeDefaults: makeDefaults,
            makeLegacyItem: { text in TestPrompt(id: "legacy", name: "Custom Instruction", enabled: true, instruction: text) }
        )
    }

    // a) New config (nil) -> 3 inactive examples
    let fresh = migrate(nil, nil)
    expect(!fresh.didMigrateLegacyDefault, "Fresh nil config does not mark legacy migration")
    expect(fresh.items.count == 3 && fresh.items.allSatisfy { !$0.enabled }, "Fresh config gets 3 inactive example prompts")

    // b) Unmodified legacy Task Conversion alone -> replaced by 3 inactive examples
    let legacyOnly = migrate([
        TestPrompt(
            id: "task-conversion",
            name: "Task Conversion",
            enabled: true,
            instruction: CustomOCRPromptMigration.legacyTaskConversionInstruction
        )
    ], nil)
    expect(legacyOnly.didMigrateLegacyDefault, "Legacy-only config marks migration")
    expect(legacyOnly.items.count == 3 && legacyOnly.items.allSatisfy { !$0.enabled }, "Legacy-only migrates to 3 inactive examples")

    // c) Legacy Task Conversion + user prompt -> removes legacy, preserves user prompt
    let mixed = migrate([
        TestPrompt(id: "task-conversion", name: "Task Conversion", enabled: true, instruction: CustomOCRPromptMigration.legacyTaskConversionInstruction),
        TestPrompt(id: "user-1", name: "My Prompt", enabled: true, instruction: "Custom rule")
    ], nil)
    expect(mixed.didMigrateLegacyDefault, "Mixed config marks legacy removal")
    expect(mixed.items.count == 1 && mixed.items[0].id == "user-1", "User prompt preserved when legacy removed")

    // d) Modified Task Conversion -> kept untouched
    let modifiedLegacy = migrate([
        TestPrompt(id: "task-conversion", name: "Task Conversion", enabled: true, instruction: "User customized rule")
    ], nil)
    expect(!modifiedLegacy.didMigrateLegacyDefault, "Customized Task Conversion is not stripped")
    expect(modifiedLegacy.items.count == 1 && modifiedLegacy.items[0].instruction == "User customized rule", "Customized instruction preserved")

    // e) Intentionally empty [] -> kept empty
    let emptySaved = migrate([], nil)
    expect(!emptySaved.didMigrateLegacyDefault && emptySaved.items.isEmpty, "Intentionally empty config stays empty")

    print("ALL SAFE COLLECTION BINDING TESTS PASSED")
}

@main
enum SafeCollectionTestRunner {
    static func main() {
        runSafeCollectionBindingTests()
    }
}
