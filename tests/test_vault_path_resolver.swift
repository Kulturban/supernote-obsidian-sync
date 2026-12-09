import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAILED: \(message)\n", stderr)
        exit(1)
    }
}

private func runVaultPathResolverTests() {
    let tempRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("supsidian-vault-resolver-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let vaultA = tempRoot.appendingPathComponent("VaultA", isDirectory: true)
    let vaultB = tempRoot.appendingPathComponent("VaultB", isDirectory: true)
    let vaultAObsidian = vaultA.appendingPathComponent(".obsidian", isDirectory: true)
    let vaultBObsidian = vaultB.appendingPathComponent(".obsidian", isDirectory: true)
    let vaultBStudy = vaultB.appendingPathComponent("Studium/Psycho", isDirectory: true)
    let sourceDir = tempRoot.appendingPathComponent("Supernote/Notes", isDirectory: true)

    try! FileManager.default.createDirectory(at: vaultAObsidian, withIntermediateDirectories: true)
    try! FileManager.default.createDirectory(at: vaultBObsidian, withIntermediateDirectories: true)
    try! FileManager.default.createDirectory(at: vaultBStudy, withIntermediateDirectories: true)
    try! FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)

    let canonicalVaultA = vaultA.resolvingSymlinksInPath().standardizedFileURL
    let canonicalVaultB = vaultB.resolvingSymlinksInPath().standardizedFileURL
    let canonicalVaultBStudy = vaultBStudy.resolvingSymlinksInPath().standardizedFileURL

    // 1. Canonical path resolution rules ("" / "." / relative / absolute / external vault without default)
    let rootFromEmpty = VaultPathResolver.resolveTargetDirectory(folder: "", defaultVaultDir: canonicalVaultA.path)
    let rootFromDot = VaultPathResolver.resolveTargetDirectory(folder: ".", defaultVaultDir: canonicalVaultA.path)
    let subFromRel = VaultPathResolver.resolveTargetDirectory(folder: "Inbox/Sub", defaultVaultDir: canonicalVaultA.path)
    let extWithDefault = VaultPathResolver.resolveTargetDirectory(folder: canonicalVaultBStudy.path, defaultVaultDir: canonicalVaultA.path)
    let extWithoutDefault = VaultPathResolver.resolveTargetDirectory(folder: canonicalVaultBStudy.path, defaultVaultDir: "")
    let relWithoutDefault = VaultPathResolver.resolveTargetDirectory(folder: "Inbox", defaultVaultDir: "")

    expect(rootFromEmpty == canonicalVaultA, "Empty folder resolves to default vault root")
    expect(rootFromDot == canonicalVaultA, "Dot folder resolves to default vault root")
    expect(subFromRel == canonicalVaultA.appendingPathComponent("Inbox/Sub"), "Relative folder appends cleanly")
    expect(extWithDefault == canonicalVaultBStudy, "Absolute path overrides default vault")
    expect(extWithoutDefault == canonicalVaultBStudy, "Absolute path resolves even when default vault is empty")
    expect(relWithoutDefault == nil, "Relative path requires a default vault")

    // 2. .obsidian upward discovery + fallback
    let foundRootB = VaultPathResolver.findVaultRoot(for: canonicalVaultBStudy, fallbackVaultDir: canonicalVaultA.path)
    expect(foundRootB == canonicalVaultB, "Upward .obsidian search finds VaultB instead of fallback VaultA")

    let subfolderNoMarker = canonicalVaultA.appendingPathComponent("Deep/Nested")
    let fallbackToA = VaultPathResolver.findVaultRoot(for: subfolderNoMarker, fallbackVaultDir: canonicalVaultA.path)
    expect(fallbackToA == canonicalVaultA, "Finds VaultA via .obsidian / fallback")

    // 3. Stored folder formatting (dot for explicit root override, relative inside vault, FULL path outside vault)
    expect(
        VaultPathResolver.formatStoredFolderPath(
            chosenURL: canonicalVaultA,
            defaultVaultDir: canonicalVaultA.path,
            allowDotForVaultRoot: true
        ) == ".",
        "Choosing default vault root stores '.' when root override is explicit"
    )
    expect(
        VaultPathResolver.formatStoredFolderPath(
            chosenURL: canonicalVaultA,
            defaultVaultDir: canonicalVaultA.path,
            allowDotForVaultRoot: false
        ) == "",
        "Choosing default vault root in folder mapping stores ''"
    )
    expect(
        VaultPathResolver.formatStoredFolderPath(
            chosenURL: canonicalVaultA.appendingPathComponent("Class/Week1"),
            defaultVaultDir: canonicalVaultA.path,
            allowDotForVaultRoot: true
        ) == "Class/Week1",
        "Subfolder inside default vault stores relative subpath"
    )
    expect(
        VaultPathResolver.formatStoredFolderPath(
            chosenURL: canonicalVaultBStudy,
            defaultVaultDir: canonicalVaultA.path,
            allowDotForVaultRoot: true
        ) == canonicalVaultBStudy.path,
        "External vault folder preserves FULL absolute path (never lastPathComponent)"
    )

    // 4. Display labels in Sync Edit Studio toolbar
    expect(
        VaultPathResolver.displayLabel(for: ".", defaultVaultDir: canonicalVaultA.path) == "Vault Root",
        "Dot displays Vault Root"
    )
    expect(
        VaultPathResolver.displayLabel(for: canonicalVaultBStudy.path, defaultVaultDir: canonicalVaultA.path) == "VaultB / Studium/Psycho",
        "External vault folder displays VaultName / Subpath"
    )
    expect(
        VaultPathResolver.displayLabel(for: canonicalVaultB.path, defaultVaultDir: canonicalVaultA.path) == "VaultB (Root)",
        "External vault root displays VaultName (Root)"
    )

    // 5. Markdown URL resolution with per-file override vs reset vs external vault
    let noteURL = sourceDir.appendingPathComponent("Emotion.note")
    let defaultMD = VaultPathResolver.resolveMarkdownURL(
        noteURL: noteURL,
        sourceRootURL: sourceDir,
        notebookFolder: "Supernote",
        customNoteName: nil,
        customFolder: nil,
        defaultVaultDir: canonicalVaultA.path
    )
    expect(defaultMD == canonicalVaultA.appendingPathComponent("Supernote/Emotion.md"), "Default notebook markdown path")

    let overrideDotMD = VaultPathResolver.resolveMarkdownURL(
        noteURL: noteURL,
        sourceRootURL: sourceDir,
        notebookFolder: "Supernote",
        customNoteName: nil,
        customFolder: ".",
        defaultVaultDir: canonicalVaultA.path
    )
    expect(overrideDotMD == canonicalVaultA.appendingPathComponent("Emotion.md"), "'.' override resolves to VaultA root")

    let overrideExternalMD = VaultPathResolver.resolveMarkdownURL(
        noteURL: noteURL,
        sourceRootURL: sourceDir,
        notebookFolder: "Supernote",
        customNoteName: "Mindmap Custom.md",
        customFolder: canonicalVaultBStudy.path,
        defaultVaultDir: canonicalVaultA.path
    )
    expect(
        overrideExternalMD == canonicalVaultA.appendingPathComponent("Supernote/Mindmap Custom.md"),
        "Out-of-vault customFolder must be ignored and fall back to notebook folder while keeping customNoteName"
    )

    let overrideWithinVaultMD = VaultPathResolver.resolveMarkdownURL(
        noteURL: noteURL,
        sourceRootURL: sourceDir,
        notebookFolder: "Supernote",
        customNoteName: "Mindmap Custom.md",
        customFolder: "Archive/2026",
        defaultVaultDir: canonicalVaultA.path
    )
    expect(
        overrideWithinVaultMD == canonicalVaultA.appendingPathComponent("Archive/2026/Mindmap Custom.md"),
        "Subfolder customFolder within configured vault + custom note name resolves cleanly"
    )

    // 6. Strict within-vault boundary validation (Sync Edit Studio)
    expect(
        VaultPathResolver.isURLInsideVault(canonicalVaultA, vaultRoot: canonicalVaultA),
        "Vault root is inside vault"
    )
    expect(
        VaultPathResolver.isURLInsideVault(
            canonicalVaultA.appendingPathComponent("Archive/2026"),
            vaultRoot: canonicalVaultA
        ),
        "Subfolder is inside vault"
    )
    expect(
        !VaultPathResolver.isURLInsideVault(canonicalVaultBStudy, vaultRoot: canonicalVaultA),
        "External vault directory is NOT inside VaultA"
    )
    expect(
        VaultPathResolver.normalizeFolderWithinVault(rawFolder: ".", vaultRoot: canonicalVaultA) == ".",
        "Dot normalizes to '.'"
    )
    expect(
        VaultPathResolver.normalizeFolderWithinVault(rawFolder: canonicalVaultA.path, vaultRoot: canonicalVaultA) == ".",
        "Vault root absolute path normalizes to '.'"
    )
    expect(
        VaultPathResolver.normalizeFolderWithinVault(
            rawFolder: canonicalVaultA.appendingPathComponent("Topics/Neuro").path,
            vaultRoot: canonicalVaultA
        ) == "Topics/Neuro",
        "Absolute path inside vault normalizes to relative subpath"
    )
    expect(
        VaultPathResolver.normalizeFolderWithinVault(rawFolder: canonicalVaultBStudy.path, vaultRoot: canonicalVaultA) == nil,
        "Absolute path outside configured vault is rejected (nil)"
    )
    expect(
        VaultPathResolver.normalizeFolderWithinVault(rawFolder: "../VaultB/Psycho", vaultRoot: canonicalVaultA) == nil,
        "Parent traversal outside vault is rejected (nil)"
    )

    // 7. External-vault notebook (Settings -> Folders) restricts custom override to THAT notebook's vault (VaultB)
    let externalNotebookDefault = VaultPathResolver.resolveMarkdownURL(
        noteURL: noteURL,
        sourceRootURL: sourceDir,
        notebookFolder: canonicalVaultBStudy.path,
        customNoteName: nil,
        customFolder: "SubfolderInB",
        defaultVaultDir: canonicalVaultA.path
    )
    expect(
        externalNotebookDefault == canonicalVaultB.appendingPathComponent("SubfolderInB/Emotion.md"),
        "Override inside notebook's external VaultB works cleanly"
    )
    let externalNotebookCrossEscape = VaultPathResolver.resolveMarkdownURL(
        noteURL: noteURL,
        sourceRootURL: sourceDir,
        notebookFolder: canonicalVaultBStudy.path,
        customNoteName: nil,
        customFolder: canonicalVaultA.path,
        defaultVaultDir: canonicalVaultA.path
    )
    expect(
        externalNotebookCrossEscape == canonicalVaultBStudy.appendingPathComponent("Emotion.md"),
        "Override pointing to VaultA for a VaultB notebook is rejected and falls back to VaultB notebook folder"
    )

    // 8. Subfolder mirroring inside sourceDir (clean filename + mirrored subfolder structure)
    let subfolderNote = sourceDir
        .appendingPathComponent("Dietlimoos", isDirectory: true)
        .appendingPathComponent("PICTS.note")
    let mirroredSubfolderMD = VaultPathResolver.resolveMarkdownURL(
        noteURL: subfolderNote,
        sourceRootURL: sourceDir,
        notebookFolder: "Supernote",
        customNoteName: nil,
        customFolder: nil,
        defaultVaultDir: canonicalVaultA.path
    )
    expect(
        mirroredSubfolderMD == canonicalVaultA.appendingPathComponent("Supernote/Dietlimoos/PICTS.md"),
        "Subfolder note mirrors relative folder path with clean filename"
    )

    let nestedNote = sourceDir
        .appendingPathComponent("2025", isDirectory: true)
        .appendingPathComponent("Mathe", isDirectory: true)
        .appendingPathComponent("Test.note")
    let mirroredNestedMD = VaultPathResolver.resolveMarkdownURL(
        noteURL: nestedNote,
        sourceRootURL: sourceDir,
        notebookFolder: "Supernote",
        customNoteName: nil,
        customFolder: nil,
        defaultVaultDir: canonicalVaultA.path
    )
    expect(
        mirroredNestedMD == canonicalVaultA.appendingPathComponent("Supernote/2025/Mathe/Test.md"),
        "Multi-level subfolder note mirrors full relative subpath"
    )

    let overriddenSubfolderMD = VaultPathResolver.resolveMarkdownURL(
        noteURL: subfolderNote,
        sourceRootURL: sourceDir,
        notebookFolder: "Supernote",
        customNoteName: nil,
        customFolder: "Archive/2026",
        defaultVaultDir: canonicalVaultA.path
    )
    expect(
        overriddenSubfolderMD == canonicalVaultA.appendingPathComponent("Archive/2026/PICTS.md"),
        "Explicit customFolder overrides subfolder mirroring while keeping clean filename"
    )

    print("All VaultPathResolver tests passed!")
}

@main
struct VaultPathResolverTestRunner {
    static func main() {
        runVaultPathResolverTests()
    }
}
