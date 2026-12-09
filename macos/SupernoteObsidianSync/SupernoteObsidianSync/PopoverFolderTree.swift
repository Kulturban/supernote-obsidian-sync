import Foundation

// MARK: - Selection State

enum FolderSelectionState: Equatable {
    case none
    case partial
    case all

    var systemImage: String {
        switch self {
        case .none: return "square"
        case .partial: return "minus.square.fill"
        case .all: return "checkmark.square.fill"
        }
    }

    var isActive: Bool {
        self != .none
    }
}

// MARK: - Tree File Protocol

protocol PopoverTreeFileRepresentable: Identifiable {
    var path: String { get }
    var relativeLabel: String { get }
    var isPending: Bool { get }
}

extension PopoverTreeFileRepresentable {
    var fileName: String {
        (relativeLabel as NSString).lastPathComponent
    }
}

// MARK: - Folder Overlap Resolver

enum FolderOverlapResolver {
    static func standardizedPath(_ rawPath: String) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let resolved = URL(fileURLWithPath: expanded, isDirectory: true)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
        if resolved.count > 1 && resolved.hasSuffix("/") {
            return String(resolved.dropLast())
        }
        return resolved
    }

    static func excludedChildSourcePaths(for sourceDir: String, allSourceDirs: [String]) -> [String] {
        let root = standardizedPath(sourceDir)
        guard !root.isEmpty else { return [] }
        let prefix = root == "/" ? "/" : root + "/"

        var excluded = Set<String>()
        for candidateRaw in allSourceDirs {
            let candidate = standardizedPath(candidateRaw)
            guard !candidate.isEmpty, candidate != root else { continue }
            if candidate.hasPrefix(prefix) {
                excluded.insert(candidate)
            }
        }
        return excluded.sorted()
    }

    static func isPath(_ candidatePath: String, insideAny excludedPaths: [String]) -> Bool {
        guard !excludedPaths.isEmpty else { return false }
        let candidate = standardizedPath(candidatePath)
        guard !candidate.isEmpty else { return false }
        for excl in excludedPaths {
            if candidate == excl || candidate.hasPrefix(excl == "/" ? "/" : excl + "/") {
                return true
            }
        }
        return false
    }

    static func overlappingChildNames(
        forSourceDir sourceDir: String,
        others: [(name: String, sourceDir: String)]
    ) -> [String] {
        let root = standardizedPath(sourceDir)
        guard !root.isEmpty else { return [] }
        let prefix = root == "/" ? "/" : root + "/"

        var names: [String] = []
        for entry in others {
            let candidate = standardizedPath(entry.sourceDir)
            guard !candidate.isEmpty, candidate != root else { continue }
            if candidate.hasPrefix(prefix) {
                let label = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
                names.append(label.isEmpty ? (candidate as NSString).lastPathComponent : label)
            }
        }
        return names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}

// MARK: - Hierarchical Folder Tree Nodes

struct PopoverSubfolderNode<File: PopoverTreeFileRepresentable>: Identifiable {
    let id: String
    let name: String
    let relativePath: String
    let depth: Int
    let subfolders: [PopoverSubfolderNode<File>]
    let directFiles: [File]

    var allFiles: [File] {
        subfolders.flatMap(\.allFiles) + directFiles
    }

    var allPendingFiles: [File] {
        allFiles.filter(\.isPending)
    }

    var allSyncedFiles: [File] {
        allFiles.filter { !$0.isPending }
    }

    var pendingCount: Int {
        allPendingFiles.count
    }

    var syncedCount: Int {
        allSyncedFiles.count
    }

    var totalCount: Int {
        allFiles.count
    }

    func selectionState(selectedPaths: Set<String>) -> FolderSelectionState {
        let pending = allPendingFiles
        guard !pending.isEmpty else { return .none }
        let selectedCount = pending.filter { selectedPaths.contains($0.path) }.count
        if selectedCount == 0 { return .none }
        return selectedCount == pending.count ? .all : .partial
    }

    func toggledSelection(selectedPaths: Set<String>) -> Set<String> {
        var updated = selectedPaths
        let pendingPaths = allPendingFiles.map(\.path)
        if selectionState(selectedPaths: selectedPaths) == .all {
            for path in pendingPaths {
                updated.remove(path)
            }
        } else {
            for path in pendingPaths {
                updated.insert(path)
            }
        }
        return updated
    }

    func visibleSubfolders(includeSynced: Bool) -> [PopoverSubfolderNode<File>] {
        includeSynced ? subfolders : subfolders.filter { $0.pendingCount > 0 }
    }

    func visibleDirectFiles(includeSynced: Bool, showSyncedWhenNoPending: Bool) -> [File] {
        if includeSynced || showSyncedWhenNoPending {
            return directFiles
        }
        return directFiles.filter(\.isPending)
    }
}

struct PopoverFolderRoot<File: PopoverTreeFileRepresentable> {
    let notebookID: UUID
    let subfolders: [PopoverSubfolderNode<File>]
    let directFiles: [File]

    var allFiles: [File] {
        subfolders.flatMap(\.allFiles) + directFiles
    }

    var allPendingFiles: [File] {
        allFiles.filter(\.isPending)
    }

    var allSyncedFiles: [File] {
        allFiles.filter { !$0.isPending }
    }

    var pendingCount: Int {
        allPendingFiles.count
    }

    var syncedCount: Int {
        allSyncedFiles.count
    }

    var totalCount: Int {
        allFiles.count
    }

    func selectionState(selectedPaths: Set<String>) -> FolderSelectionState {
        let pending = allPendingFiles
        guard !pending.isEmpty else { return .none }
        let selectedCount = pending.filter { selectedPaths.contains($0.path) }.count
        if selectedCount == 0 { return .none }
        return selectedCount == pending.count ? .all : .partial
    }

    func toggledSelection(selectedPaths: Set<String>) -> Set<String> {
        var updated = selectedPaths
        let pendingPaths = allPendingFiles.map(\.path)
        if selectionState(selectedPaths: selectedPaths) == .all {
            for path in pendingPaths {
                updated.remove(path)
            }
        } else {
            for path in pendingPaths {
                updated.insert(path)
            }
        }
        return updated
    }

    func visibleSubfolders(includeSynced: Bool) -> [PopoverSubfolderNode<File>] {
        includeSynced ? subfolders : subfolders.filter { $0.pendingCount > 0 }
    }

    func visibleDirectFiles(includeSynced: Bool) -> [File] {
        if includeSynced || pendingCount == 0 {
            return directFiles
        }
        return directFiles.filter(\.isPending)
    }
}

enum PopoverFolderTreeBuilder {
    private final class MutableNode<File: PopoverTreeFileRepresentable> {
        let name: String
        let relativePath: String
        let depth: Int
        var children: [String: MutableNode<File>] = [:]
        var directFiles: [File] = []

        init(name: String, relativePath: String, depth: Int) {
            self.name = name
            self.relativePath = relativePath
            self.depth = depth
        }

        func insert(components: ArraySlice<String>, file: File) {
            guard let head = components.first else {
                directFiles.append(file)
                return
            }
            if components.count == 1 {
                directFiles.append(file)
                return
            }

            let childRelPath = relativePath.isEmpty ? head : "\(relativePath)/\(head)"
            let child: MutableNode<File>
            if let existing = children[head] {
                child = existing
            } else {
                child = MutableNode<File>(name: head, relativePath: childRelPath, depth: depth + 1)
                children[head] = child
            }
            child.insert(components: components.dropFirst(), file: file)
        }

        func freezeChildren(notebookID: UUID) -> [PopoverSubfolderNode<File>] {
            children.values
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                .map { child in
                    PopoverSubfolderNode(
                        id: "\(notebookID.uuidString)::\(child.relativePath)",
                        name: child.name,
                        relativePath: child.relativePath,
                        depth: child.depth,
                        subfolders: child.freezeChildren(notebookID: notebookID),
                        directFiles: child.directFiles.sorted {
                            $0.fileName.localizedCaseInsensitiveCompare($1.fileName) == .orderedAscending
                        }
                    )
                }
        }
    }

    static func build<File: PopoverTreeFileRepresentable>(
        notebookID: UUID,
        files: [File]
    ) -> PopoverFolderRoot<File> {
        let root = MutableNode<File>(name: "", relativePath: "", depth: 0)

        for file in files {
            let parts = file.relativeLabel
                .split(separator: "/", omittingEmptySubsequences: true)
                .map(String.init)
            if parts.isEmpty {
                root.directFiles.append(file)
            } else {
                root.insert(components: parts[...], file: file)
            }
        }

        return PopoverFolderRoot(
            notebookID: notebookID,
            subfolders: root.freezeChildren(notebookID: notebookID),
            directFiles: root.directFiles.sorted {
                $0.fileName.localizedCaseInsensitiveCompare($1.fileName) == .orderedAscending
            }
        )
    }
}

enum SyncPartnerPullPolicy {
    /// Only full "Sync All" (no targeted folder or file filter) should automatically
    /// trigger a Supernote Partner cloud pull when the setting is enabled.
    /// Targeted local syncs (Save & Sync in Edit Studio, Sync Selected, single-file,
    /// subfolder, and folder syncs) always run immediately against local files.
    static func shouldOpenSupernotePartnerBeforeSync(
        settingEnabled: Bool,
        folderName: String?,
        filePaths: [String]
    ) -> Bool {
        guard settingEnabled else { return false }
        let hasFolder = !(folderName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasFiles = filePaths.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return !hasFolder && !hasFiles
    }
}
