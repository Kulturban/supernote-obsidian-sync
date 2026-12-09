import Foundation

enum VaultPathResolver {
    static func isExplicitAbsoluteOrTilde(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("/") || trimmed.hasPrefix("~")
    }

    static func cleanRelativeSubpath(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let parts = trimmed
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
            .filter { $0 != "." && $0 != ".." }
        return parts.joined(separator: "/")
    }

    static func expandedStandardizedURL(for rawPath: String) -> URL? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded).resolvingSymlinksInPath().standardizedFileURL
    }

    static func resolveTargetDirectory(folder: String, defaultVaultDir: String) -> URL? {
        let cleaned = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned == "." {
            return expandedStandardizedURL(for: defaultVaultDir)
        }
        if isExplicitAbsoluteOrTilde(cleaned) {
            return expandedStandardizedURL(for: cleaned)
        }
        guard let baseVault = expandedStandardizedURL(for: defaultVaultDir) else {
            return nil
        }
        let rel = cleanRelativeSubpath(cleaned)
        return rel.isEmpty
            ? baseVault
            : baseVault.appendingPathComponent(rel).resolvingSymlinksInPath().standardizedFileURL
    }

    static func findVaultRoot(for directoryURL: URL, fallbackVaultDir: String? = nil) -> URL {
        let current = directoryURL.resolvingSymlinksInPath().standardizedFileURL
        var candidate: URL? = current

        while let dir = candidate {
            let obsidianMarker = dir.appendingPathComponent(".obsidian")
            if FileManager.default.fileExists(atPath: obsidianMarker.path) {
                return dir
            }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path {
                break
            }
            candidate = parent
        }

        if let fallbackVaultDir,
           let fallbackURL = expandedStandardizedURL(for: fallbackVaultDir) {
            if current.path == fallbackURL.path || current.path.hasPrefix(fallbackURL.path + "/") {
                return fallbackURL
            }
        }

        return current
    }

    static func detectVaultRootIfPresent(for directoryURL: URL) -> URL? {
        var candidate: URL? = directoryURL.resolvingSymlinksInPath().standardizedFileURL
        while let dir = candidate {
            let obsidianMarker = dir.appendingPathComponent(".obsidian")
            if FileManager.default.fileExists(atPath: obsidianMarker.path) {
                return dir
            }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path {
                break
            }
            candidate = parent
        }
        return nil
    }

    static func detectVaultName(for directoryURL: URL) -> String? {
        detectVaultRootIfPresent(for: directoryURL)?.lastPathComponent
    }

    static func formatStoredFolderPath(
        chosenURL: URL,
        defaultVaultDir: String,
        allowDotForVaultRoot: Bool
    ) -> String {
        let chosenPath = chosenURL.resolvingSymlinksInPath().standardizedFileURL.path
        if let defaultVaultURL = expandedStandardizedURL(for: defaultVaultDir) {
            let defaultVaultPath = defaultVaultURL.path
            if chosenPath == defaultVaultPath {
                return allowDotForVaultRoot ? "." : ""
            }
            if chosenPath.hasPrefix(defaultVaultPath + "/") {
                return String(chosenPath.dropFirst(defaultVaultPath.count + 1))
            }
        }
        return chosenPath
    }

    static func formatStoredAttachmentPath(
        chosenURL: URL,
        effectiveVaultRoot: URL
    ) -> String {
        let chosenPath = chosenURL.resolvingSymlinksInPath().standardizedFileURL.path
        let vaultPath = effectiveVaultRoot.resolvingSymlinksInPath().standardizedFileURL.path
        if chosenPath == vaultPath {
            return ""
        }
        if chosenPath.hasPrefix(vaultPath + "/") {
            return String(chosenPath.dropFirst(vaultPath.count + 1))
        }
        return chosenPath
    }

    static func displayLabel(for folderValue: String, defaultVaultDir: String) -> String {
        let cleaned = folderValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned == "." {
            return "Vault Root"
        }
        if isExplicitAbsoluteOrTilde(cleaned) {
            if let resolved = expandedStandardizedURL(for: cleaned),
               let vaultRoot = detectVaultRootIfPresent(for: resolved) {
                let vaultName = vaultRoot.lastPathComponent
                if resolved.path == vaultRoot.path {
                    return "\(vaultName) (Root)"
                }
                if resolved.path.hasPrefix(vaultRoot.path + "/") {
                    let rel = String(resolved.path.dropFirst(vaultRoot.path.count + 1))
                    return "\(vaultName) / \(rel)"
                }
            }
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let expanded = (cleaned as NSString).expandingTildeInPath
            if expanded == home {
                return "~"
            }
            if expanded.hasPrefix(home + "/") {
                return "~" + String(expanded.dropFirst(home.count))
            }
            return cleaned
        }
        return cleanRelativeSubpath(cleaned).isEmpty ? "Vault Root" : cleanRelativeSubpath(cleaned)
    }

    static func isURLInsideVault(_ url: URL, vaultRoot: URL) -> Bool {
        let targetPath = url.resolvingSymlinksInPath().standardizedFileURL.path
        let vaultPath = vaultRoot.resolvingSymlinksInPath().standardizedFileURL.path
        return targetPath == vaultPath || targetPath.hasPrefix(vaultPath + "/")
    }

    static func normalizeFolderWithinVault(rawFolder: String, vaultRoot: URL) -> String? {
        let cleaned = rawFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty {
            return ""
        }
        if cleaned == "." {
            return "."
        }

        let vaultPath = vaultRoot.resolvingSymlinksInPath().standardizedFileURL.path
        if isExplicitAbsoluteOrTilde(cleaned) {
            guard let candidateURL = expandedStandardizedURL(for: cleaned) else {
                return nil
            }
            let candidatePath = candidateURL.path
            if candidatePath == vaultPath {
                return "."
            }
            if candidatePath.hasPrefix(vaultPath + "/") {
                return String(candidatePath.dropFirst(vaultPath.count + 1))
            }
            return nil
        }

        let rawParts = cleaned.split(separator: "/", omittingEmptySubsequences: true)
        if rawParts.contains("..") {
            return nil
        }

        let rel = cleanRelativeSubpath(cleaned)
        return rel.isEmpty ? "." : rel
    }

    static func resolveMarkdownURL(
        noteURL: URL,
        sourceRootURL: URL,
        notebookFolder: String,
        customNoteName: String?,
        customFolder: String?,
        defaultVaultDir: String
    ) -> URL? {
        guard let notebookDir = resolveTargetDirectory(
            folder: notebookFolder,
            defaultVaultDir: defaultVaultDir
        ) else {
            return nil
        }

        let noteDir = noteURL.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent().path
        let rootPath = sourceRootURL.resolvingSymlinksInPath().standardizedFileURL.path
        let relativeSubfolder: String?
        if noteDir == rootPath {
            relativeSubfolder = ""
        } else if noteDir.hasPrefix(rootPath + "/") {
            relativeSubfolder = String(noteDir.dropFirst(rootPath.count + 1))
        } else {
            relativeSubfolder = nil
        }

        let notebookVault = findVaultRoot(for: notebookDir, fallbackVaultDir: defaultVaultDir)
        let targetDir: URL
        if let customFolder = customFolder?.trimmingCharacters(in: .whitespacesAndNewlines),
           !customFolder.isEmpty,
           let normalizedWithinVault = normalizeFolderWithinVault(
               rawFolder: customFolder,
               vaultRoot: notebookVault
           ),
           !normalizedWithinVault.isEmpty,
           let resolvedOverride = resolveTargetDirectory(
               folder: normalizedWithinVault,
               defaultVaultDir: notebookVault.path
           ) {
            targetDir = resolvedOverride
        } else if let rel = relativeSubfolder, !rel.isEmpty {
            targetDir = notebookDir.appendingPathComponent(rel).resolvingSymlinksInPath().standardizedFileURL
        } else {
            targetDir = notebookDir
        }

        let rawName: String
        if let customName = customNoteName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !customName.isEmpty {
            rawName = customName
        } else {
            let folderName = noteURL.deletingLastPathComponent().lastPathComponent
            let rawFilename = noteURL.lastPathComponent
            let fileStem: String
            if rawFilename.lowercased().hasSuffix(".pdf.mark") {
                let pdfName = String(rawFilename.dropLast(5))
                fileStem = (pdfName as NSString).deletingPathExtension
            } else {
                fileStem = noteURL.deletingPathExtension().lastPathComponent
            }
            if relativeSubfolder != nil || folderName == sourceRootURL.lastPathComponent {
                rawName = fileStem
            } else {
                rawName = "\(folderName) - \(fileStem)"
            }
        }

        let forbidden = CharacterSet(charactersIn: "\\/:*?\"<>|")
        let cleanedScalars = rawName.unicodeScalars.filter { !forbidden.contains($0) }
        var safeStem = String(String.UnicodeScalarView(cleanedScalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if safeStem.lowercased().hasSuffix(".md") {
            safeStem = String(safeStem.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let finalStem = safeStem.isEmpty ? "Untitled Supernote" : safeStem
        return targetDir.appendingPathComponent("\(finalStem).md")
    }
}
