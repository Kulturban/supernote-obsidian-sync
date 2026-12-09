import Foundation

private struct TestFile: PopoverTreeFileRepresentable {
    let path: String
    let relativeLabel: String
    let isPending: Bool

    var id: String { path }
}

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAILED: \(message)\n", stderr)
        exit(1)
    }
}

private func runPopoverFolderTreeTests() {
    let notebookID = UUID()

    // 1. Build multi-level tree and check sorting (subfolders A-Z before direct files A-Z)
    let files = [
        TestFile(path: "/Note/zebra.note", relativeLabel: "zebra.note", isPending: true),
        TestFile(path: "/Note/alpha.note", relativeLabel: "alpha.note", isPending: false),
        TestFile(path: "/Note/Psychomotorik/Lesson 2.note", relativeLabel: "Psychomotorik/Lesson 2.note", isPending: false),
        TestFile(path: "/Note/Dietlimoos/PICTS.note", relativeLabel: "Dietlimoos/PICTS.note", isPending: true),
        TestFile(path: "/Note/Dietlimoos/2026/Deep.note", relativeLabel: "Dietlimoos/2026/Deep.note", isPending: true),
        TestFile(path: "/Note/Dietlimoos/Anamnese.note", relativeLabel: "Dietlimoos/Anamnese.note", isPending: true),
    ]

    let tree = PopoverFolderTreeBuilder.build(notebookID: notebookID, files: files)

    // Subfolders sorted alphabetically: Dietlimoos, Psychomotorik
    expect(tree.subfolders.map(\.name) == ["Dietlimoos", "Psychomotorik"], "Subfolders sorted A-Z")
    // Root direct files sorted alphabetically by filename: alpha.note, zebra.note
    expect(tree.directFiles.map(\.fileName) == ["alpha.note", "zebra.note"], "Root files sorted A-Z")
    expect(tree.pendingCount == 4, "Recursive pending count is 4")
    expect(tree.syncedCount == 2, "Recursive synced count is 2")

    let dietlimoos = tree.subfolders[0]
    expect(dietlimoos.depth == 1, "Dietlimoos depth is 1")
    expect(dietlimoos.pendingCount == 3, "Dietlimoos recursive pending count includes nested 2026/Deep.note")
    expect(dietlimoos.subfolders.map(\.name) == ["2026"], "Nested subfolder 2026 present")
    expect(dietlimoos.subfolders[0].depth == 2, "Nested subfolder depth is 2")
    expect(dietlimoos.directFiles.map(\.fileName) == ["Anamnese.note", "PICTS.note"], "Dietlimoos direct files use clean filenames sorted A-Z")

    // 2. Visibility filtering hides 0-pending subfolders by default and reveals them when includeSynced is true
    expect(tree.visibleSubfolders(includeSynced: false).map(\.name) == ["Dietlimoos"], "0-pending Psychomotorik hidden in default mode")
    expect(tree.visibleSubfolders(includeSynced: true).map(\.name) == ["Dietlimoos", "Psychomotorik"], "0-pending Psychomotorik visible when Show Synced is active")

    // 3. Recursive Tri-State selection across root, subfolder, and individual files
    var selected: Set<String> = []
    expect(tree.selectionState(selectedPaths: selected) == .none, "Initial root selection is .none")
    expect(dietlimoos.selectionState(selectedPaths: selected) == .none, "Initial subfolder selection is .none")

    // Select a single nested file -> partial on both Dietlimoos and Root
    selected.insert("/Note/Dietlimoos/2026/Deep.note")
    expect(dietlimoos.selectionState(selectedPaths: selected) == .partial, "Nested file makes Dietlimoos .partial")
    expect(tree.selectionState(selectedPaths: selected) == .partial, "Nested file makes Root .partial")

    // Toggle Dietlimoos -> selects all 3 pending files inside Dietlimoos, Root still .partial because zebra.note is unselected
    selected = dietlimoos.toggledSelection(selectedPaths: selected)
    expect(dietlimoos.selectionState(selectedPaths: selected) == .all, "Toggling partial subfolder selects all its pending files")
    expect(tree.selectionState(selectedPaths: selected) == .partial, "Root remains .partial while zebra.note unselected")

    // Toggle Root -> selects zebra.note too -> Root becomes .all
    selected = tree.toggledSelection(selectedPaths: selected)
    expect(tree.selectionState(selectedPaths: selected) == .all, "Toggling partial root selects all pending files recursively")
    expect(selected.count == 4, "All 4 pending files selected")

    // Toggle Dietlimoos again -> deselects all 3 in Dietlimoos, leaving zebra.note
    selected = dietlimoos.toggledSelection(selectedPaths: selected)
    expect(dietlimoos.selectionState(selectedPaths: selected) == .none, "Toggling .all subfolder clears its pending files")
    expect(selected == ["/Note/zebra.note"], "Only root zebra.note remains selected")

    // 4. FolderOverlapResolver excludes child notebooks without false prefix matches
    let tempRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("supsidian-overlap-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let noteRoot = tempRoot.appendingPathComponent("Note", isDirectory: true)
    let childFolder = noteRoot.appendingPathComponent("Praktikum Dietlimoos", isDirectory: true)
    let siblingPrefix = tempRoot.appendingPathComponent("NoteArchive", isDirectory: true)
    try! FileManager.default.createDirectory(at: childFolder, withIntermediateDirectories: true)
    try! FileManager.default.createDirectory(at: siblingPrefix, withIntermediateDirectories: true)

    let allSources = [noteRoot.path + "/", childFolder.path, siblingPrefix.path]
    let excluded = FolderOverlapResolver.excludedChildSourcePaths(for: noteRoot.path, allSourceDirs: allSources)
    expect(excluded == [FolderOverlapResolver.standardizedPath(childFolder.path)], "Only strict child Praktikum Dietlimoos is excluded")
    expect(
        FolderOverlapResolver.isPath(childFolder.appendingPathComponent("Tag 5.note").path, insideAny: excluded),
        "File inside child folder is excluded"
    )
    expect(
        !FolderOverlapResolver.isPath(siblingPrefix.appendingPathComponent("Old.note").path, insideAny: excluded),
        "Sibling NoteArchive with shared name prefix is NOT excluded"
    )

    let names = FolderOverlapResolver.overlappingChildNames(
        forSourceDir: noteRoot.path,
        others: [
            (name: "Praktikum Dietlimoos", sourceDir: childFolder.path),
            (name: "Archive", sourceDir: siblingPrefix.path),
        ]
    )
    expect(names == ["Praktikum Dietlimoos"], "Overlapping child display names match")

    // SyncPartnerPullPolicy: only full Sync All triggers Supernote Partner cloud pull
    expect(
        SyncPartnerPullPolicy.shouldOpenSupernotePartnerBeforeSync(
            settingEnabled: true,
            folderName: nil,
            filePaths: []
        ) == true,
        "Full Sync All opens Supernote Partner when setting is enabled"
    )
    expect(
        SyncPartnerPullPolicy.shouldOpenSupernotePartnerBeforeSync(
            settingEnabled: false,
            folderName: nil,
            filePaths: []
        ) == false,
        "Full Sync All skips Supernote Partner when setting is disabled"
    )
    expect(
        SyncPartnerPullPolicy.shouldOpenSupernotePartnerBeforeSync(
            settingEnabled: true,
            folderName: "Note",
            filePaths: ["/tmp/Note/A.note"]
        ) == false,
        "Save & Sync / single-file sync never waits on Supernote Partner"
    )
    expect(
        SyncPartnerPullPolicy.shouldOpenSupernotePartnerBeforeSync(
            settingEnabled: true,
            folderName: nil,
            filePaths: ["/tmp/Note/A.note", "/tmp/Note/B.note"]
        ) == false,
        "Sync Selected / subfolder batch never waits on Supernote Partner"
    )
    expect(
        SyncPartnerPullPolicy.shouldOpenSupernotePartnerBeforeSync(
            settingEnabled: true,
            folderName: "Note",
            filePaths: []
        ) == false,
        "Single-folder sync runs immediately without Supernote Partner wait"
    )

    print("ALL POPOVER FOLDER TREE TESTS PASSED")
}

@main
enum PopoverFolderTreeTestRunner {
    static func main() {
        runPopoverFolderTreeTests()
    }
}
