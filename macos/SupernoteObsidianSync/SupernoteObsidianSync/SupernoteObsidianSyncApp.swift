//
//  SupernoteObsidianSyncApp.swift
//  SupernoteObsidianSync
//

import SwiftUI
import Combine
import AppKit
import PDFKit
import CryptoKit


enum NoteFileSyncStatus: Int, Equatable {
    case new = 0
    case modified = 1
    case synced = 2
}

struct NoteFileMenuItem: Identifiable, Equatable {
    let path: String
    let relativeLabel: String
    let status: NoteFileSyncStatus
    let savedEditRegionCount: Int
    let hasCustomDestination: Bool

    var id: String { path }

    var isPDF: Bool {
        let lower = relativeLabel.lowercased()
        return lower.hasSuffix(".pdf") || lower.hasSuffix(".pdf.mark")
    }

    var systemImageName: String {
        switch status {
        case .new:
            return isPDF ? "doc.richtext.fill" : "doc.badge.plus"
        case .modified:
            return "pencil.circle.fill"
        case .synced:
            return isPDF ? "doc.richtext" : "doc.text"
        }
    }

    var menuTitle: String {
        var tags: [String] = []
        switch status {
        case .new:
            tags.append("New")
        case .modified:
            tags.append("Modified")
        case .synced:
            break
        }
        if savedEditRegionCount > 0 || hasCustomDestination {
            tags.append("Edited")
        }
        if tags.isEmpty {
            return relativeLabel
        }
        return "\(relativeLabel)  •  \(tags.joined(separator: " • "))"
    }

    var syncEditMenuLabel: String {
        if savedEditRegionCount > 0 && hasCustomDestination {
            return "Sync Edit Mode (\(savedEditRegionCount) region(s), custom path)…"
        } else if savedEditRegionCount > 0 {
            return "Sync Edit Mode (\(savedEditRegionCount) region(s) saved)…"
        } else if hasCustomDestination {
            return "Sync Edit Mode (custom name/folder)…"
        }
        return "Sync Edit Mode (Select Images / Ignore Areas)…"
    }
}

struct MenuSetupStatusView: View {
    @StateObject private var model = SettingsViewModel()
    @ObservedObject private var runner = CommandRunner.shared

    var body: some View {
        let _ = runner.fileListRefreshToken

        Group {
            if runner.isSyncing {
                if let fraction = runner.syncFractionCompleted {
                    Text("🔄 Syncing (\(Int((fraction * 100).rounded()))%)")
                } else {
                    Text("🔄 Syncing…")
                }

                if !runner.syncStageSummary.isEmpty {
                    Text(runner.syncStageSummary)
                }

                if !runner.syncContextSummary.isEmpty {
                    Text(runner.syncContextSummary)
                }
            } else if runner.isRefreshingFiles {
                Text("🔄 Refreshing files from Supernote Partner…")
            } else if model.setupReady {
                Button("✅ Ready to sync") {
                    SettingsWindowController.shared.showSetup()
                }

                if !runner.lastSyncSummary.isEmpty {
                    if runner.lastSyncFailed {
                        Button(runner.lastSyncSummary) {
                            runner.showLastSyncDetails()
                        }
                    } else {
                        Text(runner.lastSyncSummary)
                    }
                }
            } else {
                Button("⚠️ Not ready to sync — Open Setup…") {
                    SettingsWindowController.shared.showSetup()
                }

                if let step = model.nextSetupStep {
                    Text("Next: \(step.title)")
                }
            }

            Divider()

            Button(runner.isSyncing ? "Sync Now (Running…)" : "Sync Now") {
                let currentModel = SettingsViewModel()

                if currentModel.setupReady {
                    CommandRunner.shared.runSyncNow(model: currentModel)
                } else {
                    SettingsWindowController.shared.showSetup()
                }
            }
            .disabled(runner.isSyncing || runner.isRefreshingFiles)

            Menu("Sync Folder") {
                if model.notebooks.isEmpty {
                    Button("No folders configured — Open Settings…") {
                        SettingsWindowController.shared.show()
                    }
                } else {
                    ForEach(model.notebooks) { notebook in
                        let folderName = notebook.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "Unnamed Folder"
                            : notebook.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let files = noteFiles(for: notebook)
                        let pendingFiles = files.filter { $0.status != .synced }
                        let syncedFiles = files.filter { $0.status == .synced }
                        let folderMenuLabel = pendingFiles.isEmpty
                            ? folderName
                            : "\(folderName) (\(pendingFiles.count) new/changed)"

                        Menu {
                            Button {
                                let currentModel = SettingsViewModel()

                                if currentModel.setupReady {
                                    CommandRunner.shared.runSyncNow(model: currentModel, folderName: folderName)
                                } else {
                                    SettingsWindowController.shared.showSetup()
                                }
                            } label: {
                                Label("Sync Entire Folder", systemImage: "arrow.triangle.2.circlepath")
                            }
                            .disabled(runner.isSyncing)

                            if !pendingFiles.isEmpty {
                                Button {
                                    let currentModel = SettingsViewModel()

                                    if currentModel.setupReady {
                                        CommandRunner.shared.runSyncNow(model: currentModel, folderName: folderName)
                                    } else {
                                        SettingsWindowController.shared.showSetup()
                                    }
                                } label: {
                                    Label("Sync New & Modified (\(pendingFiles.count))", systemImage: "sparkles")
                                }
                                .disabled(runner.isSyncing)
                            }

                            Divider()

                            if files.isEmpty {
                                Text("No files found in folder")
                            } else {
                                if !pendingFiles.isEmpty {
                                    Section("New & Modified (\(pendingFiles.count))") {
                                        ForEach(pendingFiles) { file in
                                            fileSubmenu(for: file, folderName: folderName)
                                        }
                                    }
                                }

                                if !pendingFiles.isEmpty && !syncedFiles.isEmpty {
                                    Divider()
                                }

                                if !syncedFiles.isEmpty {
                                    Section("Synced (\(syncedFiles.count))") {
                                        ForEach(syncedFiles) { file in
                                            fileSubmenu(for: file, folderName: folderName)
                                        }
                                    }
                                }
                            }
                        } label: {
                            Label(folderMenuLabel, systemImage: pendingFiles.isEmpty ? "folder" : "folder.fill.badge.plus")
                        }
                    }

                    Divider()

                    Button {
                        let currentModel = SettingsViewModel()

                        if currentModel.setupReady {
                            CommandRunner.shared.runSyncNow(model: currentModel)
                        } else {
                            SettingsWindowController.shared.showSetup()
                        }
                    } label: {
                        Label("Sync All Folders", systemImage: "arrow.triangle.2.circlepath.circle")
                    }
                    .disabled(runner.isSyncing)

                    Button {
                        let currentModel = SettingsViewModel()
                        CommandRunner.shared.refreshFilesFromSupernotePartner(model: currentModel)
                    } label: {
                        Label(
                            runner.isRefreshingFiles ? "Refreshing Files…" : "Refresh Files from Supernote Partner",
                            systemImage: "arrow.clockwise"
                        )
                    }
                    .disabled(runner.isSyncing || runner.isRefreshingFiles)
                }
            }

            Button {
                let currentModel = SettingsViewModel()
                CommandRunner.shared.refreshFilesFromSupernotePartner(model: currentModel)
            } label: {
                Label(
                    runner.isRefreshingFiles ? "Refreshing Files…" : "Refresh Files from Supernote Partner",
                    systemImage: "arrow.clockwise"
                )
            }
            .disabled(runner.isSyncing || runner.isRefreshingFiles)
        }
        .onAppear {
            model.reloadIfChanged()
        }
        .onReceive(NotificationCenter.default.publisher(for: .supsidianSettingsDidChange)) { _ in
            model.load()
        }
    }

    @ViewBuilder
    private func fileSubmenu(for file: NoteFileMenuItem, folderName: String) -> some View {
        Menu {
            Button {
                let currentModel = SettingsViewModel()
                if currentModel.setupReady {
                    CommandRunner.shared.runSyncNow(
                        model: currentModel,
                        folderName: folderName,
                        noteFilePath: file.path
                    )
                } else {
                    SettingsWindowController.shared.showSetup()
                }
            } label: {
                Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(runner.isSyncing)

            Button {
                let currentModel = SettingsViewModel()
                if currentModel.setupReady {
                    SyncEditWindowController.shared.open(
                        noteFilePath: file.path,
                        folderName: folderName
                    )
                } else {
                    SettingsWindowController.shared.showSetup()
                }
            } label: {
                Label(file.syncEditMenuLabel, systemImage: "crop")
            }
            .disabled(runner.isSyncing)
        } label: {
            Label(file.menuTitle, systemImage: file.systemImageName)
        }
    }

    private func loadProcessedState(for notebook: NotebookConfig) -> [String: String] {
        let rawStateFile = notebook.state_file.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawStateFile.isEmpty else {
            return [:]
        }

        let expandedState = (rawStateFile as NSString).expandingTildeInPath
        let stateURL: URL
        if expandedState.hasPrefix("/") {
            stateURL = URL(fileURLWithPath: expandedState)
        } else {
            stateURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/Supernote Obsidian Sync")
                .appendingPathComponent(expandedState)
        }

        guard let data = try? Data(contentsOf: stateURL),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data)
        else {
            return [:]
        }
        return decoded
    }

    private func companionMarkPath(forPDFURL pdfURL: URL) -> String? {
        let dirURL = pdfURL.deletingLastPathComponent()
        let pdfMarkURL = dirURL.appendingPathComponent("\(pdfURL.lastPathComponent).mark")
        if FileManager.default.fileExists(atPath: pdfMarkURL.path) {
            return pdfMarkURL.resolvingSymlinksInPath().path
        }
        let stemMarkURL = dirURL.appendingPathComponent("\(pdfURL.deletingPathExtension().lastPathComponent).mark")
        if FileManager.default.fileExists(atPath: stemMarkURL.path) {
            return stemMarkURL.resolvingSymlinksInPath().path
        }
        return nil
    }

    private func companionPDFPath(forMarkURL markURL: URL) -> URL {
        let dirURL = markURL.deletingLastPathComponent()
        let filename = markURL.lastPathComponent
        if filename.lowercased().hasSuffix(".pdf.mark") {
            let pdfName = String(filename.dropLast(5))
            return dirURL.appendingPathComponent(pdfName).resolvingSymlinksInPath()
        }
        let stem = markURL.deletingPathExtension().lastPathComponent
        return dirURL.appendingPathComponent("\(stem).pdf").resolvingSymlinksInPath()
    }

    private func matchesRecordedStat(atPath path: String, recordedMtimeNs: Int64, recordedSize: Int64) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let currentSize = (attrs[.size] as? NSNumber)?.int64Value,
              let modDate = attrs[.modificationDate] as? Date
        else {
            return false
        }
        if currentSize != recordedSize {
            return false
        }
        let recordedSeconds = Double(recordedMtimeNs) / 1_000_000_000.0
        let currentSeconds = modDate.timeIntervalSince1970
        return abs(currentSeconds - recordedSeconds) <= 0.005
    }

    private func isFileModified(
        atPath path: String,
        companionMarkPath: String? = nil,
        recordedSignature: String
    ) -> Bool {
        let parts = recordedSignature.split(separator: ":")
        if let companionMarkPath {
            guard parts.count == 6,
                  let markMtimeNs = Int64(parts[0]),
                  let markSize = Int64(parts[1]),
                  let pdfMtimeNs = Int64(parts[2]),
                  let pdfSize = Int64(parts[3])
            else {
                return true
            }
            let recordedPagesMode = String(parts[4])
            let recordedColorMode = String(parts[5])
            if recordedPagesMode != model.selectedAnnotatedPDFPagesMode.rawValue
                || recordedColorMode != model.selectedAnnotatedPDFColorMode.rawValue {
                return true
            }
            return !matchesRecordedStat(atPath: companionMarkPath, recordedMtimeNs: markMtimeNs, recordedSize: markSize)
                || !matchesRecordedStat(atPath: path, recordedMtimeNs: pdfMtimeNs, recordedSize: pdfSize)
        }

        guard parts.count == 2 || parts.count == 4,
              let recordedMtimeNs = Int64(parts[0]),
              let recordedSize = Int64(parts[1])
        else {
            return true
        }
        if parts.count == 4 {
            let recordedPagesMode = String(parts[2])
            let recordedColorMode = String(parts[3])
            if recordedPagesMode != model.selectedAnnotatedPDFPagesMode.rawValue
                || recordedColorMode != model.selectedAnnotatedPDFColorMode.rawValue {
                return true
            }
        }
        return !matchesRecordedStat(atPath: path, recordedMtimeNs: recordedMtimeNs, recordedSize: recordedSize)
    }

    private static func slugifyCacheStem(_ value: String) -> String {
        let lower = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let mapped = lower.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) {
                return Character(scalar)
            }
            return "_"
        }
        let parts = String(mapped).split(separator: "_").filter { !$0.isEmpty }
        return parts.isEmpty ? "notebook" : parts.joined(separator: "_")
    }

    private func loadCustomDestinationOverrides(
        forNoteURL noteURL: URL
    ) -> (customName: String?, customFolder: String?, regionCount: Int) {
        let resolvedPath = noteURL.resolvingSymlinksInPath().path
        let digest = SHA256.hash(data: Data(resolvedPath.utf8))
        let hexPrefix = digest.compactMap { String(format: "%02x", $0) }.joined().prefix(12)
        let stemSlug = Self.slugifyCacheStem(noteURL.deletingPathExtension().lastPathComponent)
        let cacheID = "\(stemSlug)-\(hexPrefix)"

        let editRegionsURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Supernote Obsidian Sync/page_cache")
            .appendingPathComponent(cacheID)
            .appendingPathComponent("edit_regions.json")

        guard let data = try? Data(contentsOf: editRegionsURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return (nil, nil, 0)
        }

        let rawName = (json["custom_note_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawFolder = (json["custom_obsidian_folder"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var totalRegions = 0
        if let pages = json["pages"] as? [[String: Any]] {
            for page in pages {
                if let regions = page["regions"] as? [[String: Any]] {
                    totalRegions += regions.count
                }
            }
        }
        return (
            (rawName?.isEmpty == false) ? rawName : nil,
            (rawFolder?.isEmpty == false) ? rawFolder : nil,
            totalRegions
        )
    }

    private func expectedObsidianMarkdownExists(
        forNoteURL noteURL: URL,
        sourceRootURL: URL,
        notebook: NotebookConfig
    ) -> Bool {
        let rawVault = model.vaultDir.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawVault.isEmpty else {
            return false
        }

        let vaultURL = URL(fileURLWithPath: (rawVault as NSString).expandingTildeInPath).resolvingSymlinksInPath()
        let overrides = loadCustomDestinationOverrides(forNoteURL: noteURL)
        let rawName: String
        if let customName = overrides.customName {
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
            if folderName == sourceRootURL.lastPathComponent {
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

        let noteFolder = (overrides.customFolder ?? notebook.obsidian_note_folder)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let mdURL = noteFolder.isEmpty
            ? vaultURL.appendingPathComponent("\(finalStem).md")
            : vaultURL.appendingPathComponent(noteFolder).appendingPathComponent("\(finalStem).md")
        return FileManager.default.fileExists(atPath: mdURL.path)
    }

    private func noteFiles(for notebook: NotebookConfig) -> [NoteFileMenuItem] {
        let rawPath = notebook.source_dir.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawPath.isEmpty else {
            return []
        }

        let expandedPath = (rawPath as NSString).expandingTildeInPath
        let rootURL = URL(fileURLWithPath: expandedPath, isDirectory: true).resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: rootURL.path),
              let enumerator = FileManager.default.enumerator(
                  at: rootURL,
                  includingPropertiesForKeys: [.isRegularFileKey],
                  options: [.skipsHiddenFiles]
              )
        else {
            return []
        }

        let stateDict = loadProcessedState(for: notebook)
        let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        var results: [NoteFileMenuItem] = []
        var seenTargetPaths = Set<String>()

        for case let fileURL as URL in enumerator {
            let ext = fileURL.pathExtension.lowercased()
            let resolvedURL: URL
            let markPath: String?

            if ext == "note" {
                resolvedURL = fileURL.resolvingSymlinksInPath()
                markPath = nil
            } else if ext == "pdf" {
                resolvedURL = fileURL.resolvingSymlinksInPath()
                markPath = companionMarkPath(forPDFURL: resolvedURL)
            } else if ext == "mark" {
                let candidatePDF = companionPDFPath(forMarkURL: fileURL)
                if FileManager.default.fileExists(atPath: candidatePDF.path) {
                    // The .pdf itself will be enumerated; skip duplicate
                    continue
                }
                resolvedURL = fileURL.resolvingSymlinksInPath()
                markPath = nil
            } else {
                continue
            }

            let resolvedPath = resolvedURL.path
            guard seenTargetPaths.insert(resolvedPath).inserted else {
                continue
            }
            let standardizedPath = resolvedURL.standardizedFileURL.path
            let recordedSignature = stateDict[resolvedPath] ?? stateDict[standardizedPath]

            let relativeLabel: String
            if resolvedPath.hasPrefix(rootPrefix) {
                relativeLabel = String(resolvedPath.dropFirst(rootPrefix.count))
            } else if standardizedPath.hasPrefix(rootPrefix) {
                relativeLabel = String(standardizedPath.dropFirst(rootPrefix.count))
            } else {
                relativeLabel = fileURL.lastPathComponent
            }

            let mdExists = expectedObsidianMarkdownExists(
                forNoteURL: resolvedURL,
                sourceRootURL: rootURL,
                notebook: notebook
            )

            let status: NoteFileSyncStatus
            if let recordedSignature, mdExists {
                status = isFileModified(
                    atPath: resolvedPath,
                    companionMarkPath: markPath,
                    recordedSignature: recordedSignature
                )
                    ? .modified
                    : .synced
            } else {
                status = .new
            }

            let editMeta = loadCustomDestinationOverrides(forNoteURL: resolvedURL)
            results.append(
                NoteFileMenuItem(
                    path: resolvedPath,
                    relativeLabel: relativeLabel,
                    status: status,
                    savedEditRegionCount: editMeta.regionCount,
                    hasCustomDestination: editMeta.customName != nil || editMeta.customFolder != nil
                )
            )
        }

        return results.sorted { lhs, rhs in
            if lhs.status != rhs.status {
                return lhs.status.rawValue < rhs.status.rawValue
            }
            return lhs.relativeLabel.localizedCaseInsensitiveCompare(rhs.relativeLabel) == .orderedAscending
        }
    }
}

@main
struct SupernoteObsidianSyncApp: App {
    @StateObject private var runner = CommandRunner.shared

    var body: some Scene {
        MenuBarExtra {
            MenuSetupStatusView()

            Button("Settings…") {
                SettingsWindowController.shared.show()
            }

            Divider()

            Button("Check for Updates…") {
                if let url = URL(string: "https://github.com/Kulturban/supernote-obsidian-sync/releases") {
                    NSWorkspace.shared.open(url)
                }
            }

            Divider()

            Button("Status") {
                CommandRunner.shared.runAndShow(["--status"], title: "Status")
            }

            Button("Diagnose") {
                CommandRunner.shared.runAndShow(["--diagnose"], title: "Diagnostics")
            }

            Button("Log") {
                CommandRunner.shared.runSilently(["--open-log"], title: "Open Log")
            }

            Divider()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
        } label: {
            if runner.isSyncing {
                if let fraction = runner.syncFractionCompleted {
                    Label("Supsidian \(Int((fraction * 100).rounded()))%", systemImage: "arrow.triangle.2.circlepath")
                } else {
                    Label("Supsidian…", systemImage: "arrow.triangle.2.circlepath")
                }
            } else if runner.isRefreshingFiles {
                Label("Supsidian…", systemImage: "arrow.triangle.2.circlepath")
            } else {
                Label("Supsidian", systemImage: "long.text.page.and.pencil")
            }
        }
    }
}

@MainActor
final class CommandRunner: ObservableObject {
    static let shared = CommandRunner()

    @Published var isSyncing = false
    @Published var isRefreshingFiles = false
    @Published var fileListRefreshToken = UUID()
    @Published var syncFractionCompleted: Double? = nil
    @Published var syncStageSummary = ""
    @Published var syncContextSummary = ""
    @Published var lastSyncSummary = ""
    @Published var lastSyncFailed = false

    private var lastSyncTitle = "Sync Now"
    private var lastSyncText = ""
    private var windowControllers: [OutputWindowController] = []

    private var cliPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/supernote-obsidian-sync/.venv/bin/supernote-obsidian-sync",
            "/opt/homebrew/bin/supernote-obsidian-sync",
            "/usr/local/bin/supernote-obsidian-sync"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
            ?? "/opt/homebrew/bin/supernote-obsidian-sync"
    }

    private init() {}

    func showLastSyncDetails() {
        guard !lastSyncText.isEmpty else { return }
        _ = OutputWindowController.show(
            title: lastSyncTitle,
            output: lastSyncText,
            reuseExisting: true
        )
    }

    private func initialOutput(for arguments: [String], title: String) -> String {
        let command = "\(cliPath) \(arguments.joined(separator: " "))"

        if arguments.contains("--once") {
            return """
            \(title)

            Looking for changed Supernote notes…
            This can take a moment if OCR is needed.

            Please wait until the result appears.

            Command:
            \(command)
            """
        }

        if arguments.contains("--diagnose") {
            return """
            Diagnostics

            Checking your setup…
            Please wait.

            Command:
            \(command)
            """
        }

        if arguments.contains("--status") {
            return """
            Status

            Checking current sync status…
            Please wait.

            Command:
            \(command)
            """
        }

        return """
        Running command…

        \(command)
        """
    }

    func runAndShow(_ arguments: [String], title: String) {
        let outputWindow = OutputWindowController.show(
            title: title,
            output: initialOutput(for: arguments, title: title)
        )

        Task {
            let result = await CommandRunner.runCommand(
                executablePath: cliPath,
                arguments: arguments
            )

            await MainActor.run {
                outputWindow.update(text: result.displayText)
            }
        }
    }

    func runSyncNow(
        model: SettingsViewModel,
        folderName: String? = nil,
        noteFilePath: String? = nil
    ) {
        let shouldOpenPartner = model.openSupernotePartnerBeforeSync
        let partnerApp = model.supernotePartnerApp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Supernote Partner"
            : model.supernotePartnerApp.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedDelay = Int(model.supernotePartnerSyncDelaySeconds.trimmingCharacters(in: .whitespacesAndNewlines))
        let delaySeconds: Int
        if let parsedDelay,
           parsedDelay > 0,
           !UInt64(parsedDelay).multipliedReportingOverflow(by: 1_000_000_000).overflow {
            delaySeconds = parsedDelay
        } else {
            delaySeconds = 15
        }

        let trimmedFolder = folderName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedFile = noteFilePath?.trimmingCharacters(in: .whitespacesAndNewlines)
        var syncArguments = ["--once"]
        let windowTitle: String
        let contextSummary: String

        if let trimmedFolder, !trimmedFolder.isEmpty {
            syncArguments.append(contentsOf: ["--folder", trimmedFolder])
        }
        if let trimmedFile, !trimmedFile.isEmpty {
            syncArguments.append(contentsOf: ["--file", trimmedFile])
            let fileLabel = URL(fileURLWithPath: trimmedFile).lastPathComponent
            windowTitle = "Sync File — \(fileLabel)"
            contextSummary = "File: \(fileLabel)"
        } else if let trimmedFolder, !trimmedFolder.isEmpty {
            windowTitle = "Sync Folder — \(trimmedFolder)"
            contextSummary = "Folder: \(trimmedFolder)"
        } else {
            windowTitle = "Sync Now"
            contextSummary = "All configured folders"
        }

        let syncRunningOutput = initialOutput(for: syncArguments, title: windowTitle)
        let progressTracker = SyncProgressTracker(
            command: commandDescription(syncArguments),
            title: windowTitle
        )

        isSyncing = true
        syncFractionCompleted = nil
        syncStageSummary = "Preparing sync…"
        syncContextSummary = contextSummary
        lastSyncTitle = windowTitle
        lastSyncText = syncRunningOutput
        lastSyncFailed = false

        Task {
            if shouldOpenPartner {
                await MainActor.run {
                    self.syncStageSummary = "Opening Supernote Partner and waiting \(delaySeconds)s…"
                }

                let openResult = await CommandRunner.openApplicationOrPath(partnerApp)
                if !openResult.succeeded {
                    await MainActor.run {
                        self.isSyncing = false
                        self.syncFractionCompleted = nil
                        self.syncStageSummary = ""
                        self.lastSyncSummary = "❌ Could not open Supernote Partner — Show Details"
                        self.lastSyncFailed = true
                        self.lastSyncText = openResult.displayText
                        self.showLastSyncDetails()
                    }
                    return
                }

                let (sleepNanoseconds, overflow) = UInt64(delaySeconds).multipliedReportingOverflow(by: 1_000_000_000)
                if !overflow && sleepNanoseconds > 0 {
                    do {
                        try await Task.sleep(nanoseconds: sleepNanoseconds)
                    } catch {
                        await MainActor.run {
                            self.isSyncing = false
                        }
                        return
                    }
                }

                guard !Task.isCancelled else {
                    await MainActor.run {
                        self.isSyncing = false
                    }
                    return
                }

                await MainActor.run {
                    self.syncStageSummary = "Looking for changed Supernote notes…"
                }
            }

            let result = await CommandRunner.runCommand(
                executablePath: cliPath,
                arguments: syncArguments,
                onProgress: { [weak self] event in
                    Task { @MainActor [weak self] in
                        guard let self, !progressTracker.isFinished else { return }
                        let progressText = progressTracker.apply(event)
                        self.syncFractionCompleted = progressTracker.fractionCompleted
                        self.syncStageSummary = progressTracker.currentStageDescription
                        self.syncContextSummary = progressTracker.currentContextSummary
                        self.lastSyncText = progressText
                    }
                }
            )

            await MainActor.run {
                progressTracker.isFinished = true
                self.isSyncing = false
                self.syncFractionCompleted = result.succeeded ? 1.0 : nil
                self.lastSyncText = result.displayText
                self.lastSyncFailed = !result.succeeded

                let summaryLabel: String
                if result.succeeded {
                    if result.displayText.contains("Changes found and synced") {
                        summaryLabel = "✅ Last sync: Changes found and synced"
                    } else if result.displayText.contains("No changes found") {
                        summaryLabel = "✅ Last sync: No changes found"
                    } else {
                        summaryLabel = "✅ Sync completed"
                    }
                } else {
                    summaryLabel = "❌ Last sync failed — Show Details"
                }

                self.lastSyncSummary = summaryLabel
                self.syncStageSummary = summaryLabel
                self.fileListRefreshToken = UUID()

                if !result.succeeded {
                    self.showLastSyncDetails()
                }
            }
        }
    }

    func refreshFilesFromSupernotePartner(model: SettingsViewModel) {
        guard !isSyncing && !isRefreshingFiles else { return }

        // Immediately rescan local folders so any files already on disk appear right away
        fileListRefreshToken = UUID()

        let partnerApp = model.supernotePartnerApp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Supernote Partner"
            : model.supernotePartnerApp.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedDelay = Int(model.supernotePartnerSyncDelaySeconds.trimmingCharacters(in: .whitespacesAndNewlines))
        let delaySeconds: Int
        if let parsedDelay,
           parsedDelay > 0,
           !UInt64(parsedDelay).multipliedReportingOverflow(by: 1_000_000_000).overflow {
            delaySeconds = min(parsedDelay, 10)
        } else {
            delaySeconds = 6
        }

        isRefreshingFiles = true

        Task {
            let openResult = await CommandRunner.openApplicationOrPath(partnerApp)
            if openResult.succeeded {
                let (sleepNanoseconds, overflow) = UInt64(delaySeconds).multipliedReportingOverflow(by: 1_000_000_000)
                if !overflow && sleepNanoseconds > 0 {
                    try? await Task.sleep(nanoseconds: sleepNanoseconds)
                }
            }

            await MainActor.run {
                self.isRefreshingFiles = false
                self.fileListRefreshToken = UUID()
                if openResult.succeeded {
                    self.lastSyncFailed = false
                    self.lastSyncSummary = "✅ Files refreshed from Supernote Partner"
                } else {
                    self.lastSyncFailed = false
                    self.lastSyncSummary = "✅ Local file list refreshed"
                }
            }
        }
    }

    func runSilently(_ arguments: [String], title: String) {
        Task {
            let result = await CommandRunner.runCommand(
                executablePath: cliPath,
                arguments: arguments
            )

            if !result.succeeded {
                showWindow(title: title, text: result.displayText)
            }
        }
    }

    func prepareSyncEditPreview(
        noteFilePath: String,
        folderName: String? = nil
    ) async throws -> SyncEditPreviewPayload {
        var arguments = ["--prepare-edit-preview", "--file", noteFilePath]
        if let folderName, !folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            arguments.append(contentsOf: ["--folder", folderName])
        }

        let result = await CommandRunner.runCommand(
            executablePath: cliPath,
            arguments: arguments
        )
        guard result.succeeded else {
            throw NSError(
                domain: "SupsidianSyncEdit",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: result.displayText]
            )
        }

        let prefix = "SUPSIDIAN_EDIT_PREVIEW:"
        for line in result.displayText.components(separatedBy: .newlines).reversed() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix(prefix) {
                let jsonString = String(trimmed.dropFirst(prefix.count))
                if let data = jsonString.data(using: .utf8) {
                    return try JSONDecoder().decode(SyncEditPreviewPayload.self, from: data)
                }
            }
        }

        throw NSError(
            domain: "SupsidianSyncEdit",
            code: 2,
            userInfo: [NSLocalizedDescriptionKey: "Could not parse Sync Edit preview output:\n\(result.displayText)"]
        )
    }

    @discardableResult
    private func showWindow(title: String, text: String) -> OutputWindowController {
        let controller = OutputWindowController(title: title, text: text)
        windowControllers.append(controller)

        controller.onClose = { [weak self, weak controller] in
            guard let controller else { return }
            self?.windowControllers.removeAll { $0 === controller }
        }

        controller.show()
        NSApp.activate(ignoringOtherApps: true)

        return controller
    }

    private func commandDescription(_ arguments: [String]) -> String {
        "\(cliPath) \(arguments.joined(separator: " "))"
    }

    private nonisolated static func openApplicationOrPath(_ appOrPath: String) async -> CommandResult {
        let trimmed = appOrPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let arguments: [String]

        if trimmed.contains("/") || trimmed.hasPrefix("~") {
            let expandedPath = (trimmed as NSString).expandingTildeInPath
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: expandedPath, isDirectory: &isDirectory)

            if exists && isDirectory.boolValue && !expandedPath.lowercased().hasSuffix(".app") {
                arguments = ["-a", expandedPath]
            } else {
                arguments = [expandedPath]
            }
        } else {
            arguments = ["-a", trimmed]
        }

        return await runCommand(
            executablePath: "/usr/bin/open",
            arguments: arguments
        )
    }

    private nonisolated static func runCommand(
        executablePath: String,
        arguments: [String],
        onProgress: (@Sendable (SyncProgressEvent) -> Void)? = nil
    ) async -> CommandResult {
        await Task.detached(priority: .userInitiated) {
            let executableURL = URL(fileURLWithPath: executablePath)

            guard FileManager.default.isExecutableFile(atPath: executablePath) else {
                return CommandResult(
                    succeeded: false,
                    displayText: """
                    Command not found or not executable.

                    Expected CLI path:
                    \(executablePath)

                    Try reinstalling with Homebrew:
                    brew reinstall kulturban/supernote-obsidian-sync/supernote-obsidian-sync
                    """
                )
            }

            let task = Process()
            task.executableURL = executableURL
            task.arguments = arguments

            let outputPipe = Pipe()
            let errorPipe = Pipe()

            task.standardOutput = outputPipe
            task.standardError = errorPipe

            let stdoutBuffer = StdoutStreamBuffer(onProgress: onProgress)
            let stderrBuffer = DataStreamBuffer()
            let outputHandle = outputPipe.fileHandleForReading
            let errorHandle = errorPipe.fileHandleForReading

            outputHandle.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                } else {
                    stdoutBuffer.append(chunk)
                }
            }

            errorHandle.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                } else {
                    stderrBuffer.append(chunk)
                }
            }

            defer {
                outputHandle.readabilityHandler = nil
                errorHandle.readabilityHandler = nil
            }

            do {
                try task.run()
                task.waitUntilExit()

                outputHandle.readabilityHandler = nil
                errorHandle.readabilityHandler = nil

                let remainingStdout = outputHandle.readDataToEndOfFile()
                let remainingStderr = errorHandle.readDataToEndOfFile()

                let output = stdoutBuffer.finish(remainingChunk: remainingStdout)
                let error = stderrBuffer.finish(remainingChunk: remainingStderr)

                if task.terminationStatus == 0 {
                    let text = output.trimmingCharacters(in: .whitespacesAndNewlines)

                    return CommandResult(
                        succeeded: true,
                        displayText: text.isEmpty ? "Done." : output
                    )
                }

                return CommandResult(
                    succeeded: false,
                    displayText: """
                    Command failed.

                    Exit code:
                    \(task.terminationStatus)

                    Command:
                    \(executablePath) \(arguments.joined(separator: " "))

                    Output:
                    \(output)

                    Error:
                    \(error)
                    """
                )
            } catch {
                outputHandle.readabilityHandler = nil
                errorHandle.readabilityHandler = nil

                return CommandResult(
                    succeeded: false,
                    displayText: """
                    Failed to run command.

                    Command:
                    \(executablePath) \(arguments.joined(separator: " "))

                    Error:
                    \(error.localizedDescription)
                    """
                )
            }
        }.value
    }
}

nonisolated struct SyncProgressEvent: Decodable, Sendable {
    let stage: String
    let notebook: String?
    let notebook_index: Int?
    let notebook_count: Int?
    let note: String?
    let note_name: String?
    let provider: String?
    let page: Int?
    let total_pages: Int?
    let changed_index: Int?
    let changed_count: Int?
}

nonisolated final class StdoutStreamBuffer: @unchecked Sendable {
    private static let progressPrefix = "SUSPIDIAN_PROGRESS:"
    private let lock = NSLock()
    private var pendingBytes = Data()
    private var outputLines: [String] = []
    private var hadTrailingNewline = false
    private let onProgress: (@Sendable (SyncProgressEvent) -> Void)?

    nonisolated init(onProgress: (@Sendable (SyncProgressEvent) -> Void)?) {
        self.onProgress = onProgress
    }

    nonisolated func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }

        var eventsToEmit: [SyncProgressEvent] = []

        lock.lock()
        pendingBytes.append(chunk)

        while let newlineIndex = pendingBytes.firstIndex(of: 0x0A) {
            let lineData = pendingBytes.subdata(in: 0..<newlineIndex)
            pendingBytes.removeSubrange(0...newlineIndex)
            hadTrailingNewline = true

            if let event = processLineData(lineData) {
                eventsToEmit.append(event)
            }
        }
        lock.unlock()

        for event in eventsToEmit {
            onProgress?(event)
        }
    }

    nonisolated func finish(remainingChunk: Data = Data()) -> String {
        var eventsToEmit: [SyncProgressEvent] = []
        let finalOutput: String

        lock.lock()
        if !remainingChunk.isEmpty {
            pendingBytes.append(remainingChunk)
        }

        while let newlineIndex = pendingBytes.firstIndex(of: 0x0A) {
            let lineData = pendingBytes.subdata(in: 0..<newlineIndex)
            pendingBytes.removeSubrange(0...newlineIndex)
            hadTrailingNewline = true

            if let event = processLineData(lineData) {
                eventsToEmit.append(event)
            }
        }

        if !pendingBytes.isEmpty {
            let lineData = pendingBytes
            pendingBytes.removeAll()
            hadTrailingNewline = false

            if let event = processLineData(lineData) {
                eventsToEmit.append(event)
            }
        }

        if outputLines.isEmpty {
            finalOutput = ""
        } else if hadTrailingNewline {
            finalOutput = outputLines.joined(separator: "\n") + "\n"
        } else {
            finalOutput = outputLines.joined(separator: "\n")
        }
        lock.unlock()

        for event in eventsToEmit {
            onProgress?(event)
        }

        return finalOutput
    }

    private nonisolated func processLineData(_ lineData: Data) -> SyncProgressEvent? {
        var line = String(decoding: lineData, as: UTF8.self)
        if line.hasSuffix("\r") {
            line.removeLast()
        }

        if line.hasPrefix(Self.progressPrefix) {
            let jsonText = String(line.dropFirst(Self.progressPrefix.count))
            if let jsonData = jsonText.data(using: .utf8),
               let event = try? JSONDecoder().decode(SyncProgressEvent.self, from: jsonData) {
                return event
            }
            return nil
        }

        outputLines.append(line)
        return nil
    }
}

nonisolated final class DataStreamBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    nonisolated init() {}

    nonisolated func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    nonisolated func finish(remainingChunk: Data = Data()) -> String {
        lock.lock()
        if !remainingChunk.isEmpty {
            data.append(remainingChunk)
        }
        let result = String(decoding: data, as: UTF8.self)
        lock.unlock()
        return result
    }
}

@MainActor
final class SyncProgressTracker {
    private let command: String
    private let title: String
    private var notebook: String?
    private var notebookIndex: Int?
    private var notebookCount: Int?
    private var noteName: String?
    private var notePath: String?
    private var provider: String?
    private var page: Int?
    private var totalPages: Int?
    private var changedIndex: Int?
    private var changedCount: Int?
    private var stage: String = "scanning"
    private var stageDescription = "Looking for changed Supernote notes…"
    private var completedNotes: [String] = []
    var isFinished = false

    init(command: String, title: String = "Sync Now") {
        self.command = command
        self.title = title
    }

    var currentStageDescription: String {
        stageDescription
    }

    var currentContextSummary: String {
        var parts: [String] = []
        if let notebook {
            if let notebookIndex, let notebookCount {
                parts.append("Folder: \(notebook) (\(notebookIndex)/\(notebookCount))")
            } else {
                parts.append("Folder: \(notebook)")
            }
        }
        if let noteName {
            parts.append("Note: \(noteName)")
        } else if let notePath {
            parts.append("Note: \(notePath)")
        }
        return parts.joined(separator: "  ·  ")
    }

    var fractionCompleted: Double? {
        let folderCount = max(notebookCount ?? 1, 1)
        let folderIndex = min(max(notebookIndex ?? 1, 1), folderCount)
        let folderBase = Double(folderIndex - 1) / Double(folderCount)
        let folderSpan = 1.0 / Double(folderCount)

        guard let totalPages, totalPages > 0 else {
            if stage == "writing_markdown" {
                return min(max(folderBase + folderSpan * 0.95, 0.0), 1.0)
            }
            if stage == "done" {
                return min(max(folderBase + folderSpan, 0.0), 1.0)
            }
            return nil
        }

        let pageRatio: Double
        if let changedIndex, let changedCount, changedCount > 0 {
            let currentChanged = min(max(changedIndex, 1), changedCount)
            pageRatio = Double(currentChanged) / Double(changedCount)
        } else {
            let currentPage = min(max(page ?? 1, 1), totalPages)
            pageRatio = Double(currentPage) / Double(totalPages)
        }
        let isHybrid = (provider == "hybrid_marker_olmocr")
        let noteFraction: Double

        switch stage {
        case "ocr":
            noteFraction = (isHybrid ? 0.7 : 0.9) * pageRatio
        case "marker":
            noteFraction = 0.7 + 0.25 * pageRatio
        case "visual_fallback":
            noteFraction = 0.95 + 0.04 * pageRatio
        case "writing_markdown":
            noteFraction = 0.99
        case "done":
            noteFraction = 1.0
        default:
            return nil
        }

        return min(max(folderBase + folderSpan * noteFraction, 0.0), 1.0)
    }

    func apply(_ event: SyncProgressEvent) -> String {
        stage = event.stage

        if let notebook = event.notebook, !notebook.isEmpty {
            self.notebook = notebook
        }
        if let notebookIndex = event.notebook_index {
            self.notebookIndex = notebookIndex
        }
        if let notebookCount = event.notebook_count {
            self.notebookCount = notebookCount
        }
        if let noteName = event.note_name, !noteName.isEmpty {
            self.noteName = noteName
        }
        if let notePath = event.note, !notePath.isEmpty {
            self.notePath = notePath
        }
        if let provider = event.provider, !provider.isEmpty {
            self.provider = provider
        }
        if let page = event.page {
            self.page = page
        }
        if let totalPages = event.total_pages {
            self.totalPages = totalPages
        }
        if let changedIndex = event.changed_index {
            self.changedIndex = changedIndex
        }
        if let changedCount = event.changed_count {
            self.changedCount = changedCount
        }

        switch event.stage {
        case "scanning":
            noteName = nil
            notePath = nil
            page = nil
            totalPages = nil
            changedIndex = nil
            changedCount = nil
            if let notebook, let notebookIndex, let notebookCount {
                stageDescription = "Scanning folder \(notebookIndex) of \(notebookCount): \(notebook)…"
            } else if let notebook {
                stageDescription = "Scanning folder: \(notebook)…"
            } else {
                stageDescription = "Scanning Supernote folder…"
            }

        case "processing":
            page = nil
            totalPages = nil
            changedIndex = nil
            changedCount = nil
            let currentNote = noteName ?? notePath ?? "note"
            stageDescription = "Processing note: \(currentNote)…"

        case "converting":
            page = nil
            totalPages = nil
            changedIndex = nil
            changedCount = nil
            let currentNote = noteName ?? notePath ?? "note"
            stageDescription = "Converting \(currentNote) to PDF…"

        case "ocr_start":
            page = nil
            totalPages = nil
            changedIndex = nil
            changedCount = nil
            let activeProvider = provider ?? "configured provider"
            stageDescription = "OCR in progress… (\(activeProvider))"

        case "ocr":
            let activeProvider = provider ?? "local OCR"
            if let page = event.page, let totalPages = event.total_pages {
                if let changedIndex = event.changed_index,
                   let changedCount = event.changed_count,
                   changedCount < totalPages {
                    let changedLabel = changedCount == 1
                        ? "1 changed page"
                        : "changed \(changedIndex) of \(changedCount)"
                    stageDescription = "OCR in progress… (\(activeProvider) — page \(page) of \(totalPages), \(changedLabel))"
                } else {
                    stageDescription = "OCR in progress… (\(activeProvider) — page \(page) of \(totalPages))"
                }
            } else if let page = event.page {
                stageDescription = "OCR in progress… (\(activeProvider) — page \(page))"
            } else {
                stageDescription = "OCR in progress… (\(activeProvider))"
            }

        case "marker":
            if let page = event.page, let totalPages = event.total_pages {
                if let changedIndex = event.changed_index,
                   let changedCount = event.changed_count,
                   changedCount < totalPages {
                    let changedLabel = changedCount == 1
                        ? "1 changed page"
                        : "changed \(changedIndex) of \(changedCount)"
                    stageDescription = "OCR in progress… (Marker layout & visuals — page \(page) of \(totalPages), \(changedLabel))"
                } else {
                    stageDescription = "OCR in progress… (Marker layout & visuals — page \(page) of \(totalPages))"
                }
            } else if let page = event.page {
                stageDescription = "OCR in progress… (Marker layout & visuals — page \(page))"
            } else {
                stageDescription = "OCR in progress… (Marker layout & visuals)"
            }

        case "visual_fallback":
            if let page = event.page, let totalPages = event.total_pages {
                if let changedIndex = event.changed_index,
                   let changedCount = event.changed_count,
                   changedCount < totalPages {
                    let checkLabel = changedCount == 1
                        ? "1 page"
                        : "\(changedIndex) of \(changedCount)"
                    stageDescription = "Checking visuals… (page \(page) of \(totalPages), \(checkLabel))"
                } else {
                    stageDescription = "Checking visuals… (page \(page) of \(totalPages))"
                }
            } else if let page = event.page {
                stageDescription = "Checking visuals… (page \(page))"
            } else {
                stageDescription = "Checking visuals…"
            }

        case "writing_markdown":
            let currentNote = noteName ?? notePath ?? "note"
            stageDescription = "Writing Markdown for \(currentNote)…"

        case "done":
            if let finishedNote = noteName ?? notePath,
               !completedNotes.contains(finishedNote) {
                completedNotes.append(finishedNote)
            }
            let currentNote = noteName ?? notePath ?? "note"
            stageDescription = "Finished note: \(currentNote)"

        default:
            stageDescription = "Sync step: \(event.stage)…"
        }

        return formattedText()
    }

    private func formattedText() -> String {
        var lines: [String] = [title, ""]

        if let notebook {
            if let notebookIndex, let notebookCount {
                lines.append("Folder: \(notebook) (\(notebookIndex) of \(notebookCount))")
            } else {
                lines.append("Folder: \(notebook)")
            }
        }

        if let noteName {
            lines.append("Note:   \(noteName)")
        } else if let notePath {
            lines.append("Note:   \(notePath)")
        }

        lines.append("Status: \(stageDescription)")

        if !completedNotes.isEmpty {
            lines.append("")
            lines.append("Completed in this run (\(completedNotes.count)):")
            for completed in completedNotes {
                lines.append("• \(completed)")
            }
        }

        lines.append("")
        lines.append("Please wait until the final summary appears.")
        lines.append("")
        lines.append("Command:")
        lines.append(command)

        return lines.joined(separator: "\n")
    }
}

struct CommandResult {
    let succeeded: Bool
    let displayText: String
}

@MainActor
final class OutputWindowProgressModel: ObservableObject {
    @Published var isVisible = false
    @Published var isRunning = false
    @Published var fractionCompleted: Double? = nil
    @Published var label = ""
    @Published var context = ""
}

struct OutputWindowProgressHeaderView: View {
    @ObservedObject var model: OutputWindowProgressModel

    var body: some View {
        if model.isVisible {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(model.label)
                        .font(.headline)
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer()

                    if let fraction = model.fractionCompleted {
                        Text("\(Int((fraction * 100).rounded()))%")
                            .font(.system(.headline, design: .monospaced))
                            .foregroundColor(.accentColor)
                    }
                }

                if !model.context.isEmpty {
                    Text(model.context)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                if let fraction = model.fractionCompleted {
                    ProgressView(value: fraction, total: 1.0)
                        .progressViewStyle(.linear)
                } else if model.isRunning {
                    ProgressView()
                        .progressViewStyle(.linear)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 12)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()
        }
    }
}

@MainActor
final class OutputWindowController: NSWindowController, NSWindowDelegate {
    private static var openControllers: [OutputWindowController] = []
    private static var sharedSyncController: OutputWindowController?

    static func show(title: String, output: String, reuseExisting: Bool = false) -> OutputWindowController {
        if reuseExisting, let existing = sharedSyncController {
            existing.window?.title = title
            existing.update(text: output)
            existing.bringToFront()
            return existing
        }

        let controller = OutputWindowController(title: title, text: output)

        openControllers.append(controller)
        if reuseExisting {
            sharedSyncController = controller
        }

        controller.onClose = { [weak controller] in
            guard let controller else { return }
            openControllers.removeAll { $0 === controller }
            if sharedSyncController === controller {
                sharedSyncController = nil
            }
        }

        controller.bringToFront()

        return controller
    }

    var onClose: (() -> Void)?

    private let textView: NSTextView
    private let progressModel = OutputWindowProgressModel()

    func update(text: String) {
        textView.string = text
    }

    func updateProgress(isRunning: Bool, fraction: Double?, label: String, context: String = "") {
        progressModel.isVisible = isRunning || fraction != nil || !label.isEmpty
        progressModel.isRunning = isRunning
        progressModel.fractionCompleted = fraction
        progressModel.label = label
        progressModel.context = context
    }

    func bringToFront() {
        guard let window else { return }
        window.level = .normal
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    init(title: String, text: String) {
        let scrollView = NSTextView.scrollableTextView()

        guard let textView = scrollView.documentView as? NSTextView else {
            fatalError("Could not create text view")
        }

        self.textView = textView

        textView.string = text
        textView.isEditable = false
        textView.isSelectable = true
        textView.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        textView.textContainerInset = NSSize(width: 16, height: 16)

        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        let headerHost = NSHostingView(rootView: OutputWindowProgressHeaderView(model: progressModel))
        headerHost.translatesAutoresizingMaskIntoConstraints = false

        let containerView = NSView(frame: NSRect(x: 0, y: 0, width: 780, height: 540))
        containerView.addSubview(headerHost)
        containerView.addSubview(scrollView)

        NSLayoutConstraint.activate([
            headerHost.topAnchor.constraint(equalTo: containerView.topAnchor),
            headerHost.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            headerHost.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: headerHost.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor)
        ])

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 540),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )

        window.title = title
        window.minSize = NSSize(width: 640, height: 420)
        window.tabbingMode = .disallowed
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.contentView = containerView
        window.center()

        super.init(window: window)

        window.delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.display()
    }

    func updateText(_ text: String) {
        textView.string = text
        textView.scrollToBeginningOfDocument(nil)
        textView.needsDisplay = true

        window?.contentView?.needsDisplay = true
        window?.display()
        window?.makeKeyAndOrderFront(nil)

        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}

// MARK: - Sync Edit Mode (Manual Image & Ignore Regions)

enum SyncEditRegionKind: String, Codable, CaseIterable, Identifiable {
    case image = "image"
    case ignore = "ignore"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .image:
            return "🖼️ Image Region (Insert as Image)"
        case .ignore:
            return "🚫 Exclude from OCR (Ignore)"
        }
    }

    var shortLabel: String {
        switch self {
        case .image:
            return "Image"
        case .ignore:
            return "Ignore OCR"
        }
    }

    var color: Color {
        switch self {
        case .image:
            return .blue
        case .ignore:
            return .red
        }
    }
}

struct SyncEditRegionItem: Codable, Identifiable, Equatable {
    var id: String
    var kind: SyncEditRegionKind
    /// Normalized 0...1000 coordinates: [ymin, xmin, ymax, xmax]
    var box_2d: [Int]
    var caption: String?

    init(
        id: String = UUID().uuidString,
        kind: SyncEditRegionKind,
        box_2d: [Int],
        caption: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.box_2d = box_2d
        self.caption = caption
    }

    var ymin: CGFloat { CGFloat(box_2d.count == 4 ? box_2d[0] : 0) }
    var xmin: CGFloat { CGFloat(box_2d.count == 4 ? box_2d[1] : 0) }
    var ymax: CGFloat { CGFloat(box_2d.count == 4 ? box_2d[2] : 0) }
    var xmax: CGFloat { CGFloat(box_2d.count == 4 ? box_2d[3] : 0) }
}

struct SyncEditPreviewPage: Codable, Identifiable, Equatable {
    let page_number: Int
    let page_hash: String
    let image_path: String
    let width: Int
    let height: Int
    var regions: [SyncEditRegionItem]

    var id: Int { page_number }
}

struct SyncEditPreviewPayload: Codable {
    let note_path: String
    let note_name: String
    let default_note_name: String?
    let custom_note_name: String?
    let default_obsidian_folder: String?
    let custom_obsidian_folder: String?
    let vault_dir: String?
    let folder_name: String
    let edit_regions_path: String
    var pages: [SyncEditPreviewPage]
}

private struct SyncEditSavedPageRecord: Codable {
    let page_number: Int
    let page_hash: String
    let regions: [SyncEditRegionItem]
}

private struct SyncEditSavedFileRecord: Codable {
    let schema_version: Int
    let note_path: String
    let custom_note_name: String
    let custom_obsidian_folder: String
    let updated_at: String
    let pages: [SyncEditSavedPageRecord]
}

@MainActor
final class SyncEditViewModel: ObservableObject {
    @Published var isLoading = false
    @Published var errorMessage = ""
    @Published var statusMessage = ""
    @Published var notePath = ""
    @Published var noteName = ""
    @Published var defaultNoteName = ""
    @Published var customNoteName = ""
    @Published var defaultObsidianFolder = ""
    @Published var customObsidianFolder = ""
    @Published var vaultDir = ""
    @Published var folderName = ""
    @Published var editRegionsPath = ""
    @Published var pages: [SyncEditPreviewPage] = []
    @Published var selectedPageNumber: Int = 1
    @Published var activeTool: SyncEditRegionKind = .image

    var currentPageIndex: Int? {
        pages.firstIndex(where: { $0.page_number == selectedPageNumber })
    }

    var currentPage: SyncEditPreviewPage? {
        guard let idx = currentPageIndex else { return pages.first }
        return pages[idx]
    }

    func load(noteFilePath: String, folderName: String?) {
        isLoading = true
        errorMessage = ""
        statusMessage = "Rendering preview pages…"
        self.notePath = noteFilePath
        self.folderName = folderName ?? ""
        self.noteName = URL(fileURLWithPath: noteFilePath).lastPathComponent

        Task {
            do {
                let payload = try await CommandRunner.shared.prepareSyncEditPreview(
                    noteFilePath: noteFilePath,
                    folderName: folderName
                )
                self.notePath = payload.note_path
                self.noteName = payload.note_name
                self.defaultNoteName = payload.default_note_name ?? payload.note_name
                self.customNoteName = (payload.custom_note_name?.isEmpty == false)
                    ? (payload.custom_note_name ?? "")
                    : self.defaultNoteName
                self.defaultObsidianFolder = payload.default_obsidian_folder ?? ""
                self.customObsidianFolder = (payload.custom_obsidian_folder?.isEmpty == false)
                    ? (payload.custom_obsidian_folder ?? "")
                    : self.defaultObsidianFolder
                self.vaultDir = payload.vault_dir ?? SettingsViewModel().vaultDir
                if !payload.folder_name.isEmpty {
                    self.folderName = payload.folder_name
                }
                self.editRegionsPath = payload.edit_regions_path
                self.pages = payload.pages
                self.selectedPageNumber = payload.pages.first?.page_number ?? 1
                self.isLoading = false
                let totalRegions = payload.pages.reduce(0) { $0 + $1.regions.count }
                if totalRegions > 0 {
                    self.statusMessage = "Loaded \(payload.pages.count) page(s) with \(totalRegions) saved region(s)."
                } else {
                    self.statusMessage = "Drag rectangles on the page to mark Image regions or Exclude from OCR regions."
                }
            } catch {
                self.isLoading = false
                self.errorMessage = error.localizedDescription
                self.statusMessage = ""
            }
        }
    }

    func chooseObsidianDestinationFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Destination Folder inside Obsidian Vault"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        let rawVault = vaultDir.trimmingCharacters(in: .whitespacesAndNewlines)
        let expandedVault = (rawVault as NSString).expandingTildeInPath
        let vaultURL = rawVault.isEmpty ? nil : URL(fileURLWithPath: expandedVault).standardizedFileURL

        if let vaultURL {
            let currentRel = customObsidianFolder.trimmingCharacters(in: .whitespacesAndNewlines)
            let startURL = currentRel.isEmpty ? vaultURL : vaultURL.appendingPathComponent(currentRel)
            panel.directoryURL = FileManager.default.fileExists(atPath: startURL.path) ? startURL : vaultURL
        }

        guard panel.runModal() == .OK, let chosenURL = panel.url else {
            return
        }

        let chosenStandard = chosenURL.standardizedFileURL.path
        if let vaultPath = vaultURL?.path, !vaultPath.isEmpty {
            if chosenStandard == vaultPath {
                customObsidianFolder = ""
                statusMessage = "Destination set to vault root."
                return
            }
            if chosenStandard.hasPrefix(vaultPath + "/") {
                customObsidianFolder = String(chosenStandard.dropFirst(vaultPath.count + 1))
                statusMessage = "Destination folder updated to '\(customObsidianFolder)'."
                return
            }
        }
        customObsidianFolder = chosenURL.lastPathComponent
        statusMessage = "Destination folder updated to '\(customObsidianFolder)'."
    }

    func resetDestinationToDefault() {
        customNoteName = defaultNoteName
        customObsidianFolder = defaultObsidianFolder
        statusMessage = "Reset filename and vault folder to defaults."
    }

    func addRegion(onPage pageNumber: Int, box2D: [Int]) {
        guard let idx = pages.firstIndex(where: { $0.page_number == pageNumber }) else {
            return
        }
        let item = SyncEditRegionItem(kind: activeTool, box_2d: box2D)
        pages[idx].regions.append(item)
        statusMessage = "Added \(activeTool.shortLabel) region on Page \(pageNumber)."
    }

    func updateRegion(onPage pageNumber: Int, regionID: String, box2D: [Int]) {
        guard let pageIdx = pages.firstIndex(where: { $0.page_number == pageNumber }),
              let regIdx = pages[pageIdx].regions.firstIndex(where: { $0.id == regionID })
        else {
            return
        }
        pages[pageIdx].regions[regIdx].box_2d = box2D
    }

    func updateRegionCaption(onPage pageNumber: Int, regionID: String, caption: String) {
        guard let pageIdx = pages.firstIndex(where: { $0.page_number == pageNumber }),
              let regIdx = pages[pageIdx].regions.firstIndex(where: { $0.id == regionID })
        else {
            return
        }
        let trimmed = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        pages[pageIdx].regions[regIdx].caption = trimmed.isEmpty ? nil : trimmed
    }

    func undoLastRegionOnCurrentPage() {
        guard let idx = currentPageIndex, !pages[idx].regions.isEmpty else { return }
        pages[idx].regions.removeLast()
        statusMessage = "Undid last region on Page \(pages[idx].page_number)."
    }

    func removeRegion(onPage pageNumber: Int, regionID: String) {
        guard let idx = pages.firstIndex(where: { $0.page_number == pageNumber }) else {
            return
        }
        pages[idx].regions.removeAll { $0.id == regionID }
        statusMessage = "Removed region."
    }

    func clearCurrentPageRegions() {
        guard let idx = currentPageIndex else { return }
        let pageNum = pages[idx].page_number
        pages[idx].regions.removeAll()
        statusMessage = "Cleared all regions on Page \(pageNum)."
    }

    @discardableResult
    func saveRegionsToDisk() -> Bool {
        guard !editRegionsPath.isEmpty else {
            errorMessage = "Edit regions path is missing."
            return false
        }

        let formatter = ISO8601DateFormatter()
        let savedPages = pages.map {
            SyncEditSavedPageRecord(
                page_number: $0.page_number,
                page_hash: $0.page_hash,
                regions: $0.regions
            )
        }
        let trimmedCustomName = customNoteName.trimmingCharacters(in: .whitespacesAndNewlines)
        let savedCustomName = (trimmedCustomName.isEmpty || trimmedCustomName == defaultNoteName)
            ? ""
            : trimmedCustomName
        let trimmedCustomFolder = customObsidianFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        let savedCustomFolder = (trimmedCustomFolder == defaultObsidianFolder)
            ? ""
            : trimmedCustomFolder

        let record = SyncEditSavedFileRecord(
            schema_version: 1,
            note_path: notePath,
            custom_note_name: savedCustomName,
            custom_obsidian_folder: savedCustomFolder,
            updated_at: formatter.string(from: Date()),
            pages: savedPages
        )

        do {
            let fileURL = URL(fileURLWithPath: editRegionsPath)
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(record)
            try data.write(to: fileURL, options: [.atomic])
            let total = pages.reduce(0) { $0 + $1.regions.count }
            statusMessage = "✅ Saved \(total) region(s). Unchanged pages will keep these regions on future updates."
            return true
        } catch {
            errorMessage = "Could not save regions: \(error.localizedDescription)"
            return false
        }
    }
}

enum SyncEditResizeHandle: CaseIterable {
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left

    func point(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft:
            return CGPoint(x: rect.minX, y: rect.minY)
        case .top:
            return CGPoint(x: rect.midX, y: rect.minY)
        case .topRight:
            return CGPoint(x: rect.maxX, y: rect.minY)
        case .right:
            return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight:
            return CGPoint(x: rect.maxX, y: rect.maxY)
        case .bottom:
            return CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomLeft:
            return CGPoint(x: rect.minX, y: rect.maxY)
        case .left:
            return CGPoint(x: rect.minX, y: rect.midY)
        }
    }
}

private enum SyncEditDragInteraction {
    case creatingNew(start: CGPoint, current: CGPoint)
    case resizing(regionID: String, handle: SyncEditResizeHandle, initialBox: [Int])
    case moving(regionID: String, initialBox: [Int])
}

struct SyncEditPageCanvasView: View {
    let page: SyncEditPreviewPage
    let activeTool: SyncEditRegionKind
    let onAddRegion: ([Int]) -> Void
    let onUpdateRegion: (String, [Int]) -> Void
    let onRemoveRegion: (String) -> Void

    @State private var interaction: SyncEditDragInteraction?
    @State private var selectedRegionID: String?

    var body: some View {
        GeometryReader { geo in
            if let nsImage = NSImage(contentsOfFile: page.image_path) {
                let imageSize = CGSize(
                    width: max(1, CGFloat(page.width)),
                    height: max(1, CGFloat(page.height))
                )
                let fitRect = Self.aspectFitRect(imageSize: imageSize, in: geo.size)

                ZStack(alignment: .topLeading) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: fitRect.width, height: fitRect.height)
                        .background(Color.white)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(Color.secondary.opacity(0.35), lineWidth: 1)
                        )
                        .position(x: fitRect.midX, y: fitRect.midY)

                    // Saved regions overlay with corner/edge resize handles
                    ForEach(Array(page.regions.enumerated()), id: \.element.id) { index, region in
                        let rect = Self.denormalizeBox(region.box_2d, in: fitRect)
                        let isSelected = selectedRegionID == region.id

                        ZStack(alignment: .topLeading) {
                            Rectangle()
                                .fill(region.kind.color.opacity(isSelected ? 0.24 : 0.16))
                                .overlay(
                                    Rectangle()
                                        .stroke(region.kind.color, lineWidth: isSelected ? 2.5 : 2)
                                )

                            HStack(spacing: 5) {
                                Text("#\(index + 1) \(region.kind.shortLabel)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(.white)

                                Button {
                                    onRemoveRegion(region.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 12))
                                        .foregroundColor(.white)
                                }
                                .buttonStyle(.plain)
                                .help("Remove this region")
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(region.kind.color.opacity(0.92))
                            .cornerRadius(4)
                            .offset(x: 4, y: 4)
                        }
                        .frame(width: max(12, rect.width), height: max(12, rect.height))
                        .position(x: rect.midX, y: rect.midY)

                        // Corner & edge resize handles
                        ForEach(SyncEditResizeHandle.allCases, id: \.self) { handle in
                            let pt = handle.point(in: rect)
                            Circle()
                                .fill(Color.white)
                                .frame(width: 11, height: 11)
                                .overlay(
                                    Circle()
                                        .stroke(region.kind.color, lineWidth: 2.2)
                                )
                                .shadow(color: .black.opacity(0.22), radius: 1.5, x: 0, y: 1)
                                .position(x: pt.x, y: pt.y)
                        }
                    }

                    // Active new-region rubberband
                    if case let .creatingNew(start, current) = interaction {
                        let clampedStart = Self.clampPoint(start, to: fitRect)
                        let clampedCurrent = Self.clampPoint(current, to: fitRect)
                        let activeRect = CGRect(
                            x: min(clampedStart.x, clampedCurrent.x),
                            y: min(clampedStart.y, clampedCurrent.y),
                            width: abs(clampedCurrent.x - clampedStart.x),
                            height: abs(clampedCurrent.y - clampedStart.y)
                        )
                        Rectangle()
                            .fill(activeTool.color.opacity(0.22))
                            .overlay(
                                Rectangle()
                                    .stroke(
                                        activeTool.color,
                                        style: StrokeStyle(lineWidth: 2, dash: [5, 3])
                                    )
                            )
                            .frame(width: activeRect.width, height: activeRect.height)
                            .position(x: activeRect.midX, y: activeRect.midY)
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            guard fitRect.width > 10, fitRect.height > 10 else { return }

                            if interaction == nil {
                                // 1. Check if drag started on any region's corner/edge resize handle
                                if let hit = Self.hitTestHandle(at: value.startLocation, regions: page.regions, fitRect: fitRect) {
                                    selectedRegionID = hit.region.id
                                    interaction = .resizing(
                                        regionID: hit.region.id,
                                        handle: hit.handle,
                                        initialBox: hit.region.box_2d
                                    )
                                } else if let hitRegion = Self.hitTestRegionBody(at: value.startLocation, regions: page.regions, fitRect: fitRect) {
                                    // 2. Or inside an existing region body to move it
                                    selectedRegionID = hitRegion.id
                                    interaction = .moving(
                                        regionID: hitRegion.id,
                                        initialBox: hitRegion.box_2d
                                    )
                                } else {
                                    // 3. Otherwise start drawing a new rectangle
                                    selectedRegionID = nil
                                    interaction = .creatingNew(start: value.startLocation, current: value.location)
                                }
                            }

                            switch interaction {
                            case .creatingNew(let start, _):
                                interaction = .creatingNew(start: start, current: value.location)

                            case .resizing(let regionID, let handle, let initialBox):
                                let dxNorm = Int(((value.translation.width / fitRect.width) * 1000.0).rounded())
                                let dyNorm = Int(((value.translation.height / fitRect.height) * 1000.0).rounded())
                                let updatedBox = Self.resizedBox(initialBox: initialBox, handle: handle, dx: dxNorm, dy: dyNorm)
                                onUpdateRegion(regionID, updatedBox)

                            case .moving(let regionID, let initialBox):
                                let dxNorm = Int(((value.translation.width / fitRect.width) * 1000.0).rounded())
                                let dyNorm = Int(((value.translation.height / fitRect.height) * 1000.0).rounded())
                                let updatedBox = Self.movedBox(initialBox: initialBox, dx: dxNorm, dy: dyNorm)
                                onUpdateRegion(regionID, updatedBox)

                            case .none:
                                break
                            }
                        }
                        .onEnded { value in
                            defer {
                                interaction = nil
                            }
                            guard fitRect.width > 10, fitRect.height > 10 else { return }

                            if case .creatingNew(let startRaw, _) = interaction {
                                let start = Self.clampPoint(startRaw, to: fitRect)
                                let end = Self.clampPoint(value.location, to: fitRect)
                                let minX = min(start.x, end.x)
                                let maxX = max(start.x, end.x)
                                let minY = min(start.y, end.y)
                                let maxY = max(start.y, end.y)
                                guard (maxX - minX) >= 12, (maxY - minY) >= 12 else { return }

                                let xmin = Int(((minX - fitRect.minX) / fitRect.width * 1000.0).rounded())
                                let xmax = Int(((maxX - fitRect.minX) / fitRect.width * 1000.0).rounded())
                                let ymin = Int(((minY - fitRect.minY) / fitRect.height * 1000.0).rounded())
                                let ymax = Int(((maxY - fitRect.minY) / fitRect.height * 1000.0).rounded())
                                let clampedBox = [
                                    max(0, min(1000, ymin)),
                                    max(0, min(1000, xmin)),
                                    max(0, min(1000, ymax)),
                                    max(0, min(1000, xmax))
                                ]
                                if clampedBox[0] < clampedBox[2] && clampedBox[1] < clampedBox[3] {
                                    onAddRegion(clampedBox)
                                }
                            }
                        }
                )
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.largeTitle)
                        .foregroundColor(.orange)
                    Text("Could not load preview image at \(page.image_path)")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private static func hitTestHandle(
        at point: CGPoint,
        regions: [SyncEditRegionItem],
        fitRect: CGRect
    ) -> (region: SyncEditRegionItem, handle: SyncEditResizeHandle)? {
        let hitRadius: CGFloat = 14
        for region in regions.reversed() {
            let rect = denormalizeBox(region.box_2d, in: fitRect)
            for handle in SyncEditResizeHandle.allCases {
                let hp = handle.point(in: rect)
                let dist = hypot(point.x - hp.x, point.y - hp.y)
                if dist <= hitRadius {
                    return (region, handle)
                }
            }
        }
        return nil
    }

    private static func hitTestRegionBody(
        at point: CGPoint,
        regions: [SyncEditRegionItem],
        fitRect: CGRect
    ) -> SyncEditRegionItem? {
        for region in regions.reversed() {
            let rect = denormalizeBox(region.box_2d, in: fitRect)
            // Leave top-left badge close button clickable
            let deleteBadgeRect = CGRect(x: rect.minX, y: rect.minY, width: min(rect.width, 130), height: min(rect.height, 28))
            if rect.contains(point) && !deleteBadgeRect.contains(point) {
                return region
            }
        }
        return nil
    }

    private static func resizedBox(
        initialBox: [Int],
        handle: SyncEditResizeHandle,
        dx: Int,
        dy: Int
    ) -> [Int] {
        guard initialBox.count == 4 else { return initialBox }
        let minSize = 20
        var ymin = initialBox[0]
        var xmin = initialBox[1]
        var ymax = initialBox[2]
        var xmax = initialBox[3]

        switch handle {
        case .topLeft:
            ymin = min(ymax - minSize, max(0, ymin + dy))
            xmin = min(xmax - minSize, max(0, xmin + dx))
        case .top:
            ymin = min(ymax - minSize, max(0, ymin + dy))
        case .topRight:
            ymin = min(ymax - minSize, max(0, ymin + dy))
            xmax = max(xmin + minSize, min(1000, xmax + dx))
        case .right:
            xmax = max(xmin + minSize, min(1000, xmax + dx))
        case .bottomRight:
            ymax = max(ymin + minSize, min(1000, ymax + dy))
            xmax = max(xmin + minSize, min(1000, xmax + dx))
        case .bottom:
            ymax = max(ymin + minSize, min(1000, ymax + dy))
        case .bottomLeft:
            ymax = max(ymin + minSize, min(1000, ymax + dy))
            xmin = min(xmax - minSize, max(0, xmin + dx))
        case .left:
            xmin = min(xmax - minSize, max(0, xmin + dx))
        }
        return [ymin, xmin, ymax, xmax]
    }

    private static func movedBox(
        initialBox: [Int],
        dx: Int,
        dy: Int
    ) -> [Int] {
        guard initialBox.count == 4 else { return initialBox }
        let height = initialBox[2] - initialBox[0]
        let width = initialBox[3] - initialBox[1]
        let clampedDX = min(max(dx, -initialBox[1]), 1000 - initialBox[3])
        let clampedDY = min(max(dy, -initialBox[0]), 1000 - initialBox[2])
        let newYMin = initialBox[0] + clampedDY
        let newXMin = initialBox[1] + clampedDX
        return [newYMin, newXMin, newYMin + height, newXMin + width]
    }

    private static func aspectFitRect(imageSize: CGSize, in containerSize: CGSize) -> CGRect {
        let padding: CGFloat = 12
        let availWidth = max(1, containerSize.width - padding * 2)
        let availHeight = max(1, containerSize.height - padding * 2)
        let scale = min(availWidth / imageSize.width, availHeight / imageSize.height)
        let fittedWidth = imageSize.width * scale
        let fittedHeight = imageSize.height * scale
        let originX = (containerSize.width - fittedWidth) / 2.0
        let originY = (containerSize.height - fittedHeight) / 2.0
        return CGRect(x: originX, y: originY, width: fittedWidth, height: fittedHeight)
    }

    private static func clampPoint(_ point: CGPoint, to rect: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(point.x, rect.minX), rect.maxX),
            y: min(max(point.y, rect.minY), rect.maxY)
        )
    }

    private static func denormalizeBox(_ box: [Int], in fitRect: CGRect) -> CGRect {
        guard box.count == 4 else { return .zero }
        let ymin = CGFloat(box[0]) / 1000.0
        let xmin = CGFloat(box[1]) / 1000.0
        let ymax = CGFloat(box[2]) / 1000.0
        let xmax = CGFloat(box[3]) / 1000.0
        return CGRect(
            x: fitRect.minX + xmin * fitRect.width,
            y: fitRect.minY + ymin * fitRect.height,
            width: (xmax - xmin) * fitRect.width,
            height: (ymax - ymin) * fitRect.height
        )
    }
}

struct SyncEditWindowView: View {
    @ObservedObject var viewModel: SyncEditViewModel
    let onClose: () -> Void
    let onSaveAndSync: (String, String?) -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Top Toolbar
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sync Edit Mode — \(viewModel.noteName)")
                            .font(.headline)
                        Text("Draw rectangles for images (inserted as pictures) or areas to exclude from OCR. Everything else is processed with normal OCR.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Picker("Draw Mode", selection: $viewModel.activeTool) {
                        ForEach(SyncEditRegionKind.allCases) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 420)

                    Button("Clear Page") {
                        viewModel.clearCurrentPageRegions()
                    }
                    .disabled(viewModel.currentPage?.regions.isEmpty ?? true)
                }

                Divider()

                // File Name & Vault Location Bar
                HStack(spacing: 12) {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.text")
                            .foregroundColor(.secondary)
                        Text("Note Name:")
                            .font(.subheadline.weight(.medium))
                        TextField(
                            viewModel.defaultNoteName.isEmpty ? "Note title" : viewModel.defaultNoteName,
                            text: $viewModel.customNoteName
                        )
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 200, maxWidth: 280)
                        Text(".md")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }

                    Divider()
                        .frame(height: 18)

                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .foregroundColor(.secondary)
                        Text("Vault Folder:")
                            .font(.subheadline.weight(.medium))
                        TextField(
                            viewModel.defaultObsidianFolder.isEmpty ? "Vault root" : viewModel.defaultObsidianFolder,
                            text: $viewModel.customObsidianFolder
                        )
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 200, maxWidth: 300)

                        Button("Choose…") {
                            viewModel.chooseObsidianDestinationFolder()
                        }
                    }

                    if viewModel.customNoteName != viewModel.defaultNoteName
                        || viewModel.customObsidianFolder != viewModel.defaultObsidianFolder {
                        Button("Reset to Default") {
                            viewModel.resetDestinationToDefault()
                        }
                        .font(.caption)
                    }

                    Spacer()
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            if viewModel.isLoading {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(viewModel.statusMessage.isEmpty ? "Preparing preview…" : viewModel.statusMessage)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !viewModel.errorMessage.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "xmark.octagon.fill")
                        .font(.largeTitle)
                        .foregroundColor(.red)
                    Text("Failed to open Sync Edit Mode")
                        .font(.headline)
                    ScrollView {
                        Text(viewModel.errorMessage)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .padding()
                    }
                    .frame(maxHeight: 240)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    // Left sidebar: Pages & Regions list
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Pages (\(viewModel.pages.count))")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 12)
                            .padding(.top, 10)
                            .padding(.bottom, 6)

                        List(viewModel.pages, selection: $viewModel.selectedPageNumber) { page in
                            HStack {
                                Text("Page \(page.page_number)")
                                    .fontWeight(page.page_number == viewModel.selectedPageNumber ? .semibold : .regular)
                                Spacer()
                                if !page.regions.isEmpty {
                                    Text("\(page.regions.count)")
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.18))
                                        .foregroundColor(.accentColor)
                                        .clipShape(Capsule())
                                }
                            }
                            .tag(page.page_number)
                        }
                        .listStyle(.sidebar)
                        .frame(minHeight: 180)

                        Divider()

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Regions on Page \(viewModel.selectedPageNumber)")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)

                            if let currentPage = viewModel.currentPage, !currentPage.regions.isEmpty {
                                ScrollView {
                                    VStack(alignment: .leading, spacing: 6) {
                                        ForEach(Array(currentPage.regions.enumerated()), id: \.element.id) { idx, region in
                                            VStack(alignment: .leading, spacing: 4) {
                                                HStack(spacing: 6) {
                                                    Circle()
                                                        .fill(region.kind.color)
                                                        .frame(width: 8, height: 8)
                                                    Text("#\(idx + 1) \(region.kind.shortLabel)")
                                                        .font(.caption.weight(.medium))
                                                    Spacer()
                                                    Button {
                                                        viewModel.removeRegion(
                                                            onPage: currentPage.page_number,
                                                            regionID: region.id
                                                        )
                                                    } label: {
                                                        Image(systemName: "trash")
                                                            .font(.caption)
                                                            .foregroundColor(.secondary)
                                                    }
                                                    .buttonStyle(.plain)
                                                }

                                                if region.kind == .image {
                                                    TextField(
                                                        "Optional caption…",
                                                        text: Binding(
                                                            get: { region.caption ?? "" },
                                                            set: { newText in
                                                                viewModel.updateRegionCaption(
                                                                    onPage: currentPage.page_number,
                                                                    regionID: region.id,
                                                                    caption: newText
                                                                )
                                                            }
                                                        )
                                                    )
                                                    .textFieldStyle(.roundedBorder)
                                                    .font(.caption)
                                                }
                                            }
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 6)
                                            .background(Color.secondary.opacity(0.08))
                                            .cornerRadius(6)
                                        }
                                    }
                                }
                            } else {
                                Text("No regions on this page.\nFull page will be sent to OCR.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(12)
                        .frame(height: 210)
                    }
                    .frame(minWidth: 200, idealWidth: 220, maxWidth: 260)

                    // Main page canvas
                    if let currentPage = viewModel.currentPage {
                        SyncEditPageCanvasView(
                            page: currentPage,
                            activeTool: viewModel.activeTool,
                            onAddRegion: { box in
                                viewModel.addRegion(onPage: currentPage.page_number, box2D: box)
                            },
                            onUpdateRegion: { regionID, box in
                                viewModel.updateRegion(
                                    onPage: currentPage.page_number,
                                    regionID: regionID,
                                    box2D: box
                                )
                            },
                            onRemoveRegion: { regionID in
                                viewModel.removeRegion(onPage: currentPage.page_number, regionID: regionID)
                            }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(nsColor: .underPageBackgroundColor))
                    } else {
                        Text("No pages available")
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }

            Divider()

            // Bottom Action Bar
            HStack(spacing: 12) {
                if let currentPage = viewModel.currentPage {
                    Button {
                        if let idx = viewModel.currentPageIndex, idx > 0 {
                            viewModel.selectedPageNumber = viewModel.pages[idx - 1].page_number
                        }
                    } label: {
                        Label("Previous Page", systemImage: "chevron.left")
                    }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .disabled((viewModel.currentPageIndex ?? 0) <= 0)

                    Text("Page \(currentPage.page_number) of \(viewModel.pages.count)")
                        .font(.subheadline)
                        .foregroundColor(.secondary)

                    Button {
                        if let idx = viewModel.currentPageIndex, idx + 1 < viewModel.pages.count {
                            viewModel.selectedPageNumber = viewModel.pages[idx + 1].page_number
                        }
                    } label: {
                        Label("Next Page", systemImage: "chevron.right")
                    }
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .disabled((viewModel.currentPageIndex ?? 0) + 1 >= viewModel.pages.count)

                    Button("Undo") {
                        viewModel.undoLastRegionOnCurrentPage()
                    }
                    .keyboardShortcut("z", modifiers: [.command])
                    .disabled(currentPage.regions.isEmpty)
                }

                Spacer()

                if !viewModel.statusMessage.isEmpty {
                    Text(viewModel.statusMessage)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Button("Cancel") {
                    onClose()
                }

                Button("Save Only") {
                    viewModel.saveRegionsToDisk()
                }
                .disabled(viewModel.isLoading || viewModel.pages.isEmpty)

                Button("Save & Sync File Now") {
                    if viewModel.saveRegionsToDisk() {
                        let targetPath = viewModel.notePath
                        let targetFolder = viewModel.folderName.isEmpty ? nil : viewModel.folderName
                        onClose()
                        onSaveAndSync(targetPath, targetFolder)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isLoading || viewModel.pages.isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(Color(nsColor: .controlBackgroundColor))
        }
        .frame(minWidth: 1120, minHeight: 820)
    }
}

@MainActor
final class SyncEditWindowController: NSWindowController, NSWindowDelegate {
    static let shared = SyncEditWindowController()

    private let viewModel = SyncEditViewModel()

    private init() {
        let visibleFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 920)
        let targetWidth = min(max(1280, visibleFrame.width * 0.84), visibleFrame.width - 40)
        let targetHeight = min(max(920, visibleFrame.height * 0.90), visibleFrame.height - 40)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: targetWidth, height: targetHeight),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Sync Edit Mode"
        window.minSize = NSSize(width: 1120, height: 820)
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self

        let rootView = SyncEditWindowView(
            viewModel: viewModel,
            onClose: { [weak self] in
                self?.window?.close()
            },
            onSaveAndSync: { notePath, folderName in
                let currentModel = SettingsViewModel()
                if currentModel.setupReady {
                    CommandRunner.shared.runSyncNow(
                        model: currentModel,
                        folderName: folderName,
                        noteFilePath: notePath
                    )
                } else {
                    SettingsWindowController.shared.showSetup()
                }
            }
        )
        window.contentView = NSHostingView(rootView: rootView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func open(noteFilePath: String, folderName: String?) {
        let fileName = URL(fileURLWithPath: noteFilePath).lastPathComponent
        window?.title = "Sync Edit Mode — \(fileName)"
        viewModel.load(noteFilePath: noteFilePath, folderName: folderName)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
