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
    var totalPages: Int? = nil
    var pagesToSync: Int? = nil
    var isPageCountApproximate: Bool = false

    var id: String { path }

    var isPDF: Bool {
        let lower = relativeLabel.lowercased()
        return lower.hasSuffix(".pdf") || lower.hasSuffix(".pdf.mark")
    }

    var systemImageName: String {
        isPDF ? "doc.richtext" : "doc.text"
    }

    var pageStatusText: String? {
        guard let targetPages = pagesToSync ?? totalPages, targetPages > 0 else {
            return nil
        }
        let unit = targetPages == 1 ? "page" : "pages"
        if status == .modified,
           let totalPages,
           totalPages > 0,
           targetPages < totalPages,
           !isPageCountApproximate {
            return "\(targetPages) of \(totalPages) pages"
        }
        if status == .modified && isPageCountApproximate {
            return "up to \(targetPages) \(unit)"
        }
        return "\(targetPages) \(unit)"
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
        let overrides = loadCustomDestinationOverrides(forNoteURL: noteURL)
        guard let mdURL = VaultPathResolver.resolveMarkdownURL(
            noteURL: noteURL,
            sourceRootURL: sourceRootURL,
            notebookFolder: notebook.obsidian_note_folder,
            customNoteName: overrides.customName,
            customFolder: overrides.customFolder,
            defaultVaultDir: model.vaultDir
        ) else {
            return false
        }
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

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppWindowLifecycleManager.shared.onOpenSettings = {
            SettingsWindowController.shared.show()
        }
        AppWindowLifecycleManager.shared.ensureMainMenu()

        DispatchQueue.main.async {
            let model = SettingsViewModel()
            if !model.setupReady {
                OnboardingWizardWindowController.shared.show()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppWindowLifecycleManager.shared.handleReopen()
    }
}

@main
struct SupernoteObsidianSyncApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var runner = CommandRunner.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView()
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
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class CommandRunner: ObservableObject {
    static let shared = CommandRunner()

    @Published var isSyncing = false
    @Published var isRefreshingFiles = false
    @Published var fileListRefreshToken = UUID()
    @Published var lastSupernoteRefreshAt: Date? = nil
    @Published var syncFractionCompleted: Double? = nil
    @Published var syncStageSummary = ""
    @Published var syncContextSummary = ""
    @Published var lastSyncSummary = ""
    @Published var lastSyncFailed = false

    private static let lastSupernoteRefreshAtKey = "supsidian.lastSupernoteRefreshAt"
    private var lastSyncTitle = "Sync Now"
    private var lastSyncText = ""
    private var windowControllers: [OutputWindowController] = []

    var cliPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/supernote-obsidian-sync/.venv/bin/supernote-obsidian-sync",
            "/opt/homebrew/bin/supernote-obsidian-sync",
            "/usr/local/bin/supernote-obsidian-sync"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
            ?? "/opt/homebrew/bin/supernote-obsidian-sync"
    }

    private init() {
        let savedTimestamp = UserDefaults.standard.double(forKey: Self.lastSupernoteRefreshAtKey)
        if savedTimestamp > 0 {
            self.lastSupernoteRefreshAt = Date(timeIntervalSince1970: savedTimestamp)
        }
    }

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
        noteFilePath: String? = nil,
        skipStabilityWait: Bool = false
    ) {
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

        if skipStabilityWait {
            syncArguments.append("--no-stability-wait")
        }

        let allowPartnerPull = SyncPartnerPullPolicy.shouldOpenSupernotePartnerBeforeSync(
            settingEnabled: model.openSupernotePartnerBeforeSync,
            folderName: trimmedFolder,
            filePaths: trimmedFile.map { [$0] } ?? []
        )

        executeSyncCommand(
            model: model,
            syncArguments: syncArguments,
            windowTitle: windowTitle,
            contextSummary: contextSummary,
            shouldOpenPartner: allowPartnerPull
        )
    }

    func runSyncSelectedFiles(
        model: SettingsViewModel,
        filePaths: [String]
    ) {
        var uniquePaths: [String] = []
        var seen = Set<String>()
        for rawPath in filePaths {
            let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && seen.insert(trimmed).inserted {
                uniquePaths.append(trimmed)
            }
        }
        guard !uniquePaths.isEmpty else { return }

        if uniquePaths.count == 1 {
            runSyncNow(model: model, noteFilePath: uniquePaths[0])
            return
        }

        var syncArguments = ["--once"]
        for path in uniquePaths {
            syncArguments.append(contentsOf: ["--file", path])
        }

        executeSyncCommand(
            model: model,
            syncArguments: syncArguments,
            windowTitle: "Sync Selected (\(uniquePaths.count) files)",
            contextSummary: "\(uniquePaths.count) selected files",
            shouldOpenPartner: false
        )
    }

    private func executeSyncCommand(
        model: SettingsViewModel,
        syncArguments: [String],
        windowTitle: String,
        contextSummary: String,
        shouldOpenPartner: Bool
    ) {
        guard !isSyncing && !isRefreshingFiles else { return }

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
                        self.lastSyncSummary = "Could not open Supernote Partner"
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
                        summaryLabel = "Last sync: Changes found and synced"
                    } else if result.displayText.contains("No changes found") {
                        summaryLabel = "Last sync: No changes found"
                    } else {
                        summaryLabel = "Sync completed"
                    }
                } else if result.displayText.contains("Obsidian is not running") {
                    summaryLabel = "Obsidian is not running"
                } else {
                    summaryLabel = "Last sync failed"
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
            delaySeconds = min(parsedDelay, 120)
        } else {
            delaySeconds = 10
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
                    let now = Date()
                    self.lastSupernoteRefreshAt = now
                    UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.lastSupernoteRefreshAtKey)
                } else {
                    self.lastSyncFailed = false
                    self.lastSyncSummary = "Supernote Partner not found — local files rescanned"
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
    let file_index: Int?
    let file_count: Int?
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
    private var fileIndex: Int?
    private var fileCount: Int?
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
        if let fileIndex, let fileCount, fileCount > 1 {
            return "Syncing \(fileIndex) of \(fileCount) — \(stageDescription)"
        }
        return stageDescription
    }

    var currentContextSummary: String {
        var parts: [String] = []
        if let fileIndex, let fileCount, fileCount > 1 {
            parts.append("File \(fileIndex) of \(fileCount)")
        }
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
        let unitCount: Int
        let unitIndex: Int
        if let fileIndex, let fileCount, fileCount > 1 {
            unitCount = fileCount
            unitIndex = min(max(fileIndex, 1), fileCount)
        } else {
            unitCount = max(notebookCount ?? 1, 1)
            unitIndex = min(max(notebookIndex ?? 1, 1), unitCount)
        }
        let unitBase = Double(unitIndex - 1) / Double(unitCount)
        let unitSpan = 1.0 / Double(unitCount)

        guard let totalPages, totalPages > 0 else {
            if stage == "writing_markdown" {
                return min(max(unitBase + unitSpan * 0.95, 0.0), 1.0)
            }
            if stage == "done" {
                return min(max(unitBase + unitSpan, 0.0), 1.0)
            }
            return fileCount ?? 0 > 1 ? unitBase : nil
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

        return min(max(unitBase + unitSpan * noteFraction, 0.0), 1.0)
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
        if let fileIndex = event.file_index {
            self.fileIndex = fileIndex
        }
        if let fileCount = event.file_count {
            self.fileCount = fileCount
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
        case "batch_file":
            page = nil
            totalPages = nil
            changedIndex = nil
            changedCount = nil
            let currentNote = noteName ?? notePath ?? "note"
            if let fileIndex, let fileCount, fileCount > 1 {
                stageDescription = "Preparing \(currentNote) (\(fileIndex) of \(fileCount))…"
            } else {
                stageDescription = "Preparing \(currentNote)…"
            }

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
        AppWindowLifecycleManager.shared.present(window)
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
        AppWindowLifecycleManager.shared.present(window)
        window?.display()
    }

    func updateText(_ text: String) {
        textView.string = text
        textView.scrollToBeginningOfDocument(nil)
        textView.needsDisplay = true

        window?.contentView?.needsDisplay = true
        window?.display()
        AppWindowLifecycleManager.shared.present(window)
    }

    func windowDidMiniaturize(_ notification: Notification) {
        AppWindowLifecycleManager.shared.windowDidMiniaturize(window)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        AppWindowLifecycleManager.shared.windowDidDeminiaturize(window)
    }

    func windowWillClose(_ notification: Notification) {
        AppWindowLifecycleManager.shared.windowWillClose(window)
        onClose?()
    }
}

// MARK: - Sync Edit Mode (Manual Image & Ignore Regions)

enum SyncEditRegionKind: String, Codable, CaseIterable, Identifiable {
    case image = "image"
    case ignore = "ignore"
    case heading = "heading"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .image:
            return "Image Region"
        case .ignore:
            return "Ignore OCR"
        case .heading:
            return "Heading"
        }
    }

    var capsuleLabel: String {
        switch self {
        case .image:
            return "Image"
        case .ignore:
            return "Ignore"
        case .heading:
            return "Heading"
        }
    }

    var shortLabel: String {
        switch self {
        case .image:
            return "Image"
        case .ignore:
            return "Ignore"
        case .heading:
            return "Heading"
        }
    }

    var systemImage: String {
        switch self {
        case .image:
            return "photo"
        case .ignore:
            return "eye.slash"
        case .heading:
            return "textformat.size"
        }
    }

    var color: Color {
        switch self {
        case .image:
            return .blue
        case .ignore:
            return .red
        case .heading:
            return .purple
        }
    }
}

struct SyncEditRegionItem: Codable, Identifiable, Equatable {
    var id: String
    var kind: SyncEditRegionKind
    /// Normalized 0...1000 coordinates: [ymin, xmin, ymax, xmax]
    var box_2d: [Int]
    var caption: String?
    var heading_level: Int?

    init(
        id: String = UUID().uuidString,
        kind: SyncEditRegionKind,
        box_2d: [Int],
        caption: String? = nil,
        heading_level: Int? = nil
    ) {
        self.id = id
        self.kind = kind
        self.box_2d = box_2d
        self.caption = caption
        if kind == .heading {
            self.heading_level = min(4, max(1, heading_level ?? 2))
        } else {
            self.heading_level = nil
        }
    }

    enum CodingKeys: String, CodingKey {
        case id
        case kind
        case box_2d
        case caption
        case heading_level
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        self.kind = try container.decode(SyncEditRegionKind.self, forKey: .kind)
        self.box_2d = try container.decode([Int].self, forKey: .box_2d)
        self.caption = try container.decodeIfPresent(String.self, forKey: .caption)
        if self.kind == .heading {
            let decodedLevel = try container.decodeIfPresent(Int.self, forKey: .heading_level) ?? 2
            self.heading_level = min(4, max(1, decodedLevel))
        } else {
            self.heading_level = nil
        }
    }

    var effectiveHeadingLevel: Int {
        min(4, max(1, heading_level ?? 2))
    }

    var badgeLabel: String {
        kind == .heading ? "H\(effectiveHeadingLevel)" : kind.shortLabel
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

private final class VaultConstrainedOpenPanelDelegate: NSObject, NSOpenSavePanelDelegate {
    let vaultRoot: URL
    let vaultName: String

    init(vaultRoot: URL, vaultName: String) {
        self.vaultRoot = vaultRoot
        self.vaultName = vaultName
    }

    func panel(_ sender: Any, validate url: URL) throws {
        guard VaultPathResolver.isURLInsideVault(url, vaultRoot: vaultRoot) else {
            throw NSError(
                domain: "SupsidianSyncEdit",
                code: 3,
                userInfo: [
                    NSLocalizedDescriptionKey: "Please choose the vault folder or a subfolder inside '\(vaultName)'."
                ]
            )
        }
    }
}

@MainActor
final class SyncEditViewModel: ObservableObject {
    enum AutoSaveStatus: Equatable {
        case idle
        case saving
        case saved
        case error(String)
    }

    @Published var isLoading = false
    @Published var errorMessage = ""
    @Published var statusMessage = ""
    @Published var destinationValidationError = ""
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
    @Published var activeHeadingLevel: Int = 2
    @Published var activeOCRProvider: OCRProvider = .localOllama
    @Published var autoSaveStatus: AutoSaveStatus = .idle

    private var activeOpenPanelDelegate: VaultConstrainedOpenPanelDelegate?
    private var initialDiskFileExisted = false
    private var initialDiskFileData: Data? = nil
    private var autoSaveTask: Task<Void, Never>? = nil
    private var isCancelling = false

    var configuredVaultURL: URL? {
        VaultPathResolver.expandedStandardizedURL(for: vaultDir)
    }

    var configuredVaultName: String {
        let name = configuredVaultURL?.lastPathComponent ?? ""
        return name.isEmpty ? "Obsidian Vault" : name
    }

    var currentPageIndex: Int? {
        pages.firstIndex(where: { $0.page_number == selectedPageNumber })
    }

    var currentPage: SyncEditPreviewPage? {
        guard let idx = currentPageIndex else { return pages.first }
        return pages[idx]
    }

    var totalRegionCount: Int {
        pages.reduce(0) { $0 + $1.regions.count }
    }

    var isNoteNameCustomized: Bool {
        customNoteName.trimmingCharacters(in: .whitespacesAndNewlines) != defaultNoteName
    }

    var isObsidianFolderCustomized: Bool {
        customObsidianFolder.trimmingCharacters(in: .whitespacesAndNewlines) != defaultObsidianFolder
    }

    var hasCustomDestination: Bool {
        isNoteNameCustomized || isObsidianFolderCustomized
    }

    var effectiveNoteFileName: String {
        let candidate = customNoteName.trimmingCharacters(in: .whitespacesAndNewlines)
        let base: String
        if !candidate.isEmpty {
            base = candidate
        } else if !defaultNoteName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            base = defaultNoteName.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            base = noteName
        }
        guard !base.isEmpty else { return "Untitled.md" }
        return base.lowercased().hasSuffix(".md") ? base : "\(base).md"
    }

    var effectiveFolderDisplayName: String {
        let candidate = customObsidianFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveValue = candidate.isEmpty ? defaultObsidianFolder : candidate
        return VaultPathResolver.displayLabel(for: effectiveValue, defaultVaultDir: vaultDir)
    }

    var effectiveFolderFullPathTooltip: String {
        let candidate = customObsidianFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveValue = candidate.isEmpty ? defaultObsidianFolder : candidate
        if let vaultURL = configuredVaultURL,
           let normalized = VaultPathResolver.normalizeFolderWithinVault(
               rawFolder: effectiveValue,
               vaultRoot: vaultURL
           ),
           let resolved = VaultPathResolver.resolveTargetDirectory(
               folder: normalized,
               defaultVaultDir: vaultURL.path
           ) {
            return "Destination inside '\(configuredVaultName)': \(resolved.path)"
        }
        return "Choose a folder inside '\(configuredVaultName)'"
    }

    func load(noteFilePath: String, folderName: String?) {
        autoSaveTask?.cancel()
        autoSaveTask = nil
        isCancelling = false
        autoSaveStatus = .idle
        initialDiskFileExisted = false
        initialDiskFileData = nil
        isLoading = true
        errorMessage = ""
        destinationValidationError = ""
        statusMessage = "Rendering preview pages…"
        self.notePath = noteFilePath
        self.folderName = folderName ?? ""
        self.noteName = URL(fileURLWithPath: noteFilePath).lastPathComponent
        self.activeOCRProvider = SettingsViewModel().selectedOCRProvider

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
                if !payload.edit_regions_path.isEmpty {
                    let diskURL = URL(fileURLWithPath: payload.edit_regions_path)
                    if FileManager.default.fileExists(atPath: diskURL.path),
                       let existingData = try? Data(contentsOf: diskURL) {
                        self.initialDiskFileExisted = true
                        self.initialDiskFileData = existingData
                    } else {
                        self.initialDiskFileExisted = false
                        self.initialDiskFileData = nil
                    }
                }
                self.pages = payload.pages
                self.selectedPageNumber = payload.pages.first?.page_number ?? 1
                self.isLoading = false
                let totalRegions = payload.pages.reduce(0) { $0 + $1.regions.count }
                if totalRegions > 0 {
                    self.statusMessage = "Loaded \(payload.pages.count) page(s) with \(totalRegions) saved region(s)."
                } else {
                    self.statusMessage = "Drag rectangles on the page to mark Image, Ignore, or Heading regions."
                }
            } catch {
                self.isLoading = false
                self.errorMessage = error.localizedDescription
                self.statusMessage = ""
            }
        }
    }

    func chooseObsidianDestinationFolder(anchorWindow: NSWindow? = nil) {
        guard let vaultURL = configuredVaultURL else {
            destinationValidationError = "No Obsidian vault is configured in Settings."
            return
        }

        let panel = NSOpenPanel()
        panel.title = "Choose Folder inside \(configuredVaultName)"
        panel.message = "Select the vault root or a subfolder inside '\(configuredVaultName)'."
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        let delegate = VaultConstrainedOpenPanelDelegate(
            vaultRoot: vaultURL,
            vaultName: configuredVaultName
        )
        activeOpenPanelDelegate = delegate
        panel.delegate = delegate

        let effectiveCurrent = customObsidianFolder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? defaultObsidianFolder
            : customObsidianFolder
        if let normalized = VaultPathResolver.normalizeFolderWithinVault(
            rawFolder: effectiveCurrent,
            vaultRoot: vaultURL
        ),
           let startURL = VaultPathResolver.resolveTargetDirectory(
               folder: normalized,
               defaultVaultDir: vaultURL.path
           ),
           FileManager.default.fileExists(atPath: startURL.path) {
            panel.directoryURL = startURL
        } else if FileManager.default.fileExists(atPath: vaultURL.path) {
            panel.directoryURL = vaultURL
        }

        let applySelection: (URL) -> Void = { [weak self] chosenURL in
            guard let self else { return }
            guard VaultPathResolver.isURLInsideVault(chosenURL, vaultRoot: vaultURL) else {
                self.destinationValidationError = "Destination must be inside '\(self.configuredVaultName)'."
                return
            }
            let storedValue = VaultPathResolver.formatStoredFolderPath(
                chosenURL: chosenURL,
                defaultVaultDir: vaultURL.path,
                allowDotForVaultRoot: true
            )
            self.customObsidianFolder = storedValue
            self.destinationValidationError = ""
            let label = VaultPathResolver.displayLabel(for: storedValue, defaultVaultDir: vaultURL.path)
            self.statusMessage = "Destination folder updated to '\(label)'."
            self.scheduleAutoSave(immediate: true)
        }

        if let anchorWindow {
            NSApp.activate(ignoringOtherApps: true)
            panel.beginSheetModal(for: anchorWindow) { [weak self] response in
                let chosenURL = response == .OK ? panel.url : nil
                Task { @MainActor [weak self] in
                    self?.activeOpenPanelDelegate = nil
                    if let chosenURL {
                        applySelection(chosenURL)
                    }
                }
            }
            return
        }

        defer { activeOpenPanelDelegate = nil }
        guard panel.runModal() == .OK, let chosenURL = panel.url else {
            return
        }
        applySelection(chosenURL)
    }

    func resetNoteNameToDefault() {
        customNoteName = defaultNoteName
        statusMessage = "Reset output filename to default."
        scheduleAutoSave(immediate: true)
    }

    func resetObsidianFolderToDefault() {
        customObsidianFolder = defaultObsidianFolder
        destinationValidationError = ""
        statusMessage = "Reset destination folder to default."
        scheduleAutoSave(immediate: true)
    }

    func resetDestinationToDefault() {
        customNoteName = defaultNoteName
        customObsidianFolder = defaultObsidianFolder
        destinationValidationError = ""
        statusMessage = "Reset filename and destination folder to defaults."
        scheduleAutoSave(immediate: true)
    }

    func scheduleAutoSave(immediate: Bool = false) {
        autoSaveTask?.cancel()
        autoSaveTask = nil
        guard !isLoading, !isCancelling, !editRegionsPath.isEmpty, !pages.isEmpty else {
            return
        }

        if immediate {
            _ = saveRegionsToDisk(isAutoSave: true)
            return
        }

        autoSaveStatus = .saving
        autoSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let self, !self.isCancelling else {
                return
            }
            _ = self.saveRegionsToDisk(isAutoSave: true)
        }
    }

    @discardableResult
    func saveAndFlush() -> Bool {
        autoSaveTask?.cancel()
        autoSaveTask = nil
        return saveRegionsToDisk(isAutoSave: false)
    }

    func cancelSessionAndRestoreDiskState() {
        isCancelling = true
        autoSaveTask?.cancel()
        autoSaveTask = nil

        if !editRegionsPath.isEmpty {
            let fileURL = URL(fileURLWithPath: editRegionsPath)
            if initialDiskFileExisted, let snapshotData = initialDiskFileData {
                try? FileManager.default.createDirectory(
                    at: fileURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try? snapshotData.write(to: fileURL, options: [.atomic])
            } else {
                try? FileManager.default.removeItem(at: fileURL)
            }
            CommandRunner.shared.fileListRefreshToken = UUID()
        }
        autoSaveStatus = .idle
    }

    func addRegion(onPage pageNumber: Int, box2D: [Int]) {
        guard let idx = pages.firstIndex(where: { $0.page_number == pageNumber }) else {
            return
        }
        let item = SyncEditRegionItem(
            kind: activeTool,
            box_2d: box2D,
            heading_level: activeTool == .heading ? activeHeadingLevel : nil
        )
        pages[idx].regions.append(item)
        statusMessage = "Added \(activeTool.shortLabel) region on Page \(pageNumber)."
        scheduleAutoSave(immediate: true)
    }

    func updateRegion(onPage pageNumber: Int, regionID: String, box2D: [Int]) {
        guard let pageIdx = pages.firstIndex(where: { $0.page_number == pageNumber }),
              let regIdx = pages[pageIdx].regions.firstIndex(where: { $0.id == regionID })
        else {
            return
        }
        pages[pageIdx].regions[regIdx].box_2d = box2D
        scheduleAutoSave(immediate: true)
    }

    func updateRegionHeadingLevel(onPage pageNumber: Int, regionID: String, level: Int) {
        guard let pageIdx = pages.firstIndex(where: { $0.page_number == pageNumber }),
              let regIdx = pages[pageIdx].regions.firstIndex(where: { $0.id == regionID }),
              pages[pageIdx].regions[regIdx].kind == .heading
        else {
            return
        }
        let clamped = min(4, max(1, level))
        pages[pageIdx].regions[regIdx].heading_level = clamped
        activeHeadingLevel = clamped
        statusMessage = "Updated heading level to H\(clamped)."
        scheduleAutoSave(immediate: true)
    }

    func updateRegionCaption(onPage pageNumber: Int, regionID: String, caption: String) {
        guard let pageIdx = pages.firstIndex(where: { $0.page_number == pageNumber }),
              let regIdx = pages[pageIdx].regions.firstIndex(where: { $0.id == regionID })
        else {
            return
        }
        let trimmed = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        pages[pageIdx].regions[regIdx].caption = trimmed.isEmpty ? nil : trimmed
        scheduleAutoSave(immediate: false)
    }

    func undoLastRegionOnCurrentPage() {
        guard let idx = currentPageIndex, !pages[idx].regions.isEmpty else { return }
        pages[idx].regions.removeLast()
        statusMessage = "Undid last region on Page \(pages[idx].page_number)."
        scheduleAutoSave(immediate: true)
    }

    func removeRegion(onPage pageNumber: Int, regionID: String) {
        guard let idx = pages.firstIndex(where: { $0.page_number == pageNumber }) else {
            return
        }
        pages[idx].regions.removeAll { $0.id == regionID }
        statusMessage = "Removed region."
        scheduleAutoSave(immediate: true)
    }

    func clearCurrentPageRegions() {
        guard let idx = currentPageIndex else { return }
        let pageNum = pages[idx].page_number
        pages[idx].regions.removeAll()
        statusMessage = "Cleared all regions on Page \(pageNum)."
        scheduleAutoSave(immediate: true)
    }

    @discardableResult
    func saveRegionsToDisk(isAutoSave: Bool = false) -> Bool {
        guard !isCancelling else { return false }
        guard !editRegionsPath.isEmpty else {
            errorMessage = "Edit regions path is missing."
            autoSaveStatus = .error(errorMessage)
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
        let savedCustomFolder: String
        if trimmedCustomFolder.isEmpty || trimmedCustomFolder == defaultObsidianFolder {
            savedCustomFolder = ""
            destinationValidationError = ""
        } else if let vaultURL = configuredVaultURL {
            guard let normalizedFolder = VaultPathResolver.normalizeFolderWithinVault(
                rawFolder: trimmedCustomFolder,
                vaultRoot: vaultURL
            ) else {
                destinationValidationError = "Destination folder must stay inside '\(configuredVaultName)'."
                statusMessage = destinationValidationError
                autoSaveStatus = .error(destinationValidationError)
                return false
            }
            destinationValidationError = ""
            savedCustomFolder = (normalizedFolder == defaultObsidianFolder) ? "" : normalizedFolder
        } else {
            destinationValidationError = "No Obsidian vault is configured in Settings."
            statusMessage = destinationValidationError
            if !isAutoSave {
                autoSaveStatus = .error(destinationValidationError)
            }
            return false
        }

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
            statusMessage = "Saved \(total) region(s). Unchanged pages keep these regions on future updates."
            autoSaveStatus = .saved
            CommandRunner.shared.fileListRefreshToken = UUID()
            return true
        } catch {
            errorMessage = "Could not save regions: \(error.localizedDescription)"
            autoSaveStatus = .error(errorMessage)
            return false
        }
    }
}

@MainActor
final class SyncEditWindowController: NSWindowController, NSWindowDelegate {
    static let shared = SyncEditWindowController()

    private let viewModel = SyncEditViewModel()

    private init() {
        let visibleFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 920)
        let targetWidth = min(max(1220, visibleFrame.width * 0.82), visibleFrame.width - 40)
        let targetHeight = min(max(840, visibleFrame.height * 0.88), visibleFrame.height - 40)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: targetWidth, height: targetHeight),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Sync Edit Mode"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 980, height: 680)
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self

        let rootView = SyncEditStudioView(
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
                        noteFilePath: notePath,
                        skipStabilityWait: true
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
        AppWindowLifecycleManager.shared.present(window)
    }

    func windowDidMiniaturize(_ notification: Notification) {
        AppWindowLifecycleManager.shared.windowDidMiniaturize(window)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        AppWindowLifecycleManager.shared.windowDidDeminiaturize(window)
    }

    func windowWillClose(_ notification: Notification) {
        window?.makeFirstResponder(nil)
        AppWindowLifecycleManager.shared.windowWillClose(window)
    }
}
