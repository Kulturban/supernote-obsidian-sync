import SwiftUI
import AppKit
import Combine
import PDFKit
import CryptoKit

// MARK: - Page Sync Metrics & Read-Only Scanner

private struct CachedPageMetrics {
    let totalPages: Int?
    let pagesToSync: Int?
    let isApproximate: Bool
}

enum MenuNoteFileScanner {
    static let notePageFingerprintVersion = "note-layer-sha256-v1"
    private static let layerKeys = ["MAINLAYER", "LAYER1", "LAYER2", "LAYER3", "BGLAYER"]

    @MainActor
    private static var metricsCache: [String: CachedPageMetrics] = [:]

    @MainActor
    static func scanFiles(for notebook: NotebookConfig, model: SettingsViewModel) -> [NoteFileMenuItem] {
        let rawPath = notebook.source_dir.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawPath.isEmpty else {
            return []
        }

        let excludedChildPaths = FolderOverlapResolver.excludedChildSourcePaths(
            for: notebook.source_dir,
            allSourceDirs: model.notebooks.map(\.source_dir)
        )

        let expandedPath = (rawPath as NSString).expandingTildeInPath
        let rootURL = URL(fileURLWithPath: expandedPath, isDirectory: true).resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: rootURL.path),
              let enumerator = FileManager.default.enumerator(
                  at: rootURL,
                  includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
                  options: [.skipsHiddenFiles]
              )
        else {
            return []
        }

        let stateDict = loadProcessedState(for: notebook)
        let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        let currentProvider = model.selectedOCRProvider
        let pagesMode = model.selectedAnnotatedPDFPagesMode.rawValue
        let colorMode = model.selectedAnnotatedPDFColorMode.rawValue

        var results: [NoteFileMenuItem] = []
        var seenTargetPaths = Set<String>()

        for case let fileURL as URL in enumerator {
            let candidateResolvedPath = fileURL.resolvingSymlinksInPath().path
            if FolderOverlapResolver.isPath(candidateResolvedPath, insideAny: excludedChildPaths) {
                if (try? fileURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    enumerator.skipDescendants()
                }
                continue
            }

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
                notebook: notebook,
                vaultDir: model.vaultDir
            )

            let status: NoteFileSyncStatus
            if let recordedSignature, mdExists {
                status = isFileModified(
                    atPath: resolvedPath,
                    companionMarkPath: markPath,
                    recordedSignature: recordedSignature,
                    pagesMode: pagesMode,
                    colorMode: colorMode
                )
                    ? .modified
                    : .synced
            } else {
                status = .new
            }

            let editMeta = loadCustomDestinationOverrides(forNoteURL: resolvedURL)
            let metrics = resolvePageMetrics(
                forURL: resolvedURL,
                companionMarkPath: markPath,
                status: status,
                provider: currentProvider,
                pagesMode: pagesMode,
                colorMode: colorMode
            )

            results.append(
                NoteFileMenuItem(
                    path: resolvedPath,
                    relativeLabel: relativeLabel,
                    status: status,
                    savedEditRegionCount: editMeta.regionCount,
                    hasCustomDestination: editMeta.customName != nil || editMeta.customFolder != nil,
                    totalPages: metrics.totalPages,
                    pagesToSync: metrics.pagesToSync,
                    isPageCountApproximate: metrics.isApproximate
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

    // MARK: - Canonical Content-Based .note Fingerprints (Parity with Python)

    static func computeNotePageFingerprints(atPath path: String) -> [String] {
        guard path.lowercased().hasSuffix(".note"),
              let fileAttrs = try? FileManager.default.attributesOfItem(atPath: path),
              let fileSizeNum = fileAttrs[.size] as? NSNumber
        else {
            return []
        }

        let fileSize = fileSizeNum.int64Value
        guard fileSize >= 8,
              let handle = FileHandle(forReadingAtPath: path)
        else {
            return []
        }
        defer { try? handle.close() }

        do {
            try handle.seek(toOffset: UInt64(fileSize - 4))
            let footerAddrData = try handle.read(upToCount: 4) ?? Data()
            guard footerAddrData.count == 4 else { return [] }
            let footerAddress = Int64(readUInt32LE(footerAddrData))

            let footer = parseMetadataBlock(handle: handle, address: footerAddress, fileSize: fileSize)
            guard !footer.isEmpty else { return [] }

            let pageAddresses = extractOrderedPageAddresses(from: footer)
            guard !pageAddresses.isEmpty else { return [] }

            var fingerprints: [String] = []
            fingerprints.reserveCapacity(pageAddresses.count)

            for pageAddress in pageAddresses {
                let pageMeta = parseMetadataBlock(handle: handle, address: pageAddress, fileSize: fileSize)
                guard !pageMeta.isEmpty else { return [] }

                let style = firstParam(pageMeta, key: "PAGESTYLE")
                let orientation = firstParam(pageMeta, key: "ORIENTATION")
                let layerInfo = firstParam(pageMeta, key: "LAYERINFO")

                var hasher = SHA256()
                hasher.update(data: Data("\(notePageFingerprintVersion)\n".utf8))
                hasher.update(data: Data("PAGESTYLE=\(style)\nORIENTATION=\(orientation)\nLAYERINFO=\(layerInfo)\n".utf8))

                let hasLayers = layerKeys.contains { pageMeta[$0] != nil }
                if hasLayers {
                    for layerKey in layerKeys {
                        let layerAddr = parseInt64(pageMeta[layerKey])
                        if layerAddr > 0 {
                            let layerMeta = parseMetadataBlock(handle: handle, address: layerAddr, fileSize: fileSize)
                            let protocolName = firstParam(layerMeta, key: "LAYERPROTOCOL")
                            let bitmapAddr = parseInt64(layerMeta["LAYERBITMAP"])
                            let bitmapBytes = bitmapAddr > 0
                                ? readRawBlock(handle: handle, address: bitmapAddr, fileSize: fileSize)
                                : Data()
                            hasher.update(data: Data("LAYER:\(layerKey):\(protocolName):\(bitmapBytes.count)\n".utf8))
                            hasher.update(data: bitmapBytes)
                            hasher.update(data: Data("\n".utf8))
                        } else {
                            hasher.update(data: Data("LAYER:\(layerKey):EMPTY\n".utf8))
                        }
                    }
                } else {
                    let dataAddr = parseInt64(pageMeta["DATA"])
                    let dataBytes = dataAddr > 0
                        ? readRawBlock(handle: handle, address: dataAddr, fileSize: fileSize)
                        : Data()
                    hasher.update(data: Data("DATA:\(dataBytes.count)\n".utf8))
                    hasher.update(data: dataBytes)
                    hasher.update(data: Data("\n".utf8))
                }

                let digest = hasher.finalize()
                let hex = digest.map { String(format: "%02x", $0) }.joined()
                fingerprints.append(hex)
            }

            return fingerprints
        } catch {
            return []
        }
    }

    // MARK: - Page Metrics Resolution & Caching

    @MainActor
    private static func resolvePageMetrics(
        forURL fileURL: URL,
        companionMarkPath: String?,
        status: NoteFileSyncStatus,
        provider: OCRProvider,
        pagesMode: String,
        colorMode: String
    ) -> CachedPageMetrics {
        let path = fileURL.path
        let statKey = fileStatSignature(atPath: path)
        let markStatKey = companionMarkPath.map { fileStatSignature(atPath: $0) } ?? ""
        let cacheURL = pageCacheFileURL(forNoteURL: fileURL)
        let cacheStatKey = fileStatSignature(atPath: cacheURL.path)
        let cacheKey = "\(path)|\(statKey)|\(markStatKey)|\(cacheStatKey)|\(status.rawValue)|\(provider.rawValue)|\(pagesMode)|\(colorMode)"

        if let cached = metricsCache[cacheKey] {
            return cached
        }

        let computed = computeUncachedPageMetrics(
            forURL: fileURL,
            companionMarkPath: companionMarkPath,
            cacheURL: cacheURL,
            status: status,
            provider: provider,
            pagesMode: pagesMode
        )

        if metricsCache.count > 512 {
            metricsCache.removeAll(keepingCapacity: true)
        }
        metricsCache[cacheKey] = computed
        return computed
    }

    private static func computeUncachedPageMetrics(
        forURL fileURL: URL,
        companionMarkPath: String?,
        cacheURL: URL,
        status: NoteFileSyncStatus,
        provider: OCRProvider,
        pagesMode: String
    ) -> CachedPageMetrics {
        let ext = fileURL.pathExtension.lowercased()
        let isIncrementalProvider: Bool
        switch provider {
        case .localOllama, .hybridMarkerOlmocr, .gemini, .claude, .openai:
            isIncrementalProvider = true
        case .mistral, .none:
            isIncrementalProvider = false
        }

        if ext == "note" {
            let fingerprints = computeNotePageFingerprints(atPath: fileURL.path)
            guard !fingerprints.isEmpty else {
                return CachedPageMetrics(totalPages: nil, pagesToSync: nil, isApproximate: false)
            }
            let total = fingerprints.count

            if status == .new || status == .synced || !isIncrementalProvider {
                return CachedPageMetrics(totalPages: total, pagesToSync: total, isApproximate: false)
            }

            if let cacheDict = loadPageCacheDictionary(at: cacheURL) {
                let cachedProvider = (cacheDict["provider"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased() ?? ""

                if !cachedProvider.isEmpty && cachedProvider != provider.rawValue {
                    return CachedPageMetrics(totalPages: total, pagesToSync: total, isApproximate: false)
                }

                let fpVersion = cacheDict["note_page_fingerprint_version"] as? String ?? ""
                if fpVersion == notePageFingerprintVersion,
                   let cachedFingerprints = cacheDict["note_page_fingerprints"] as? [String],
                   !cachedFingerprints.isEmpty {
                    let changedCount = countChangedFingerprints(
                        current: fingerprints,
                        cached: cachedFingerprints
                    )
                    if changedCount > 0 {
                        return CachedPageMetrics(totalPages: total, pagesToSync: changedCount, isApproximate: false)
                    }
                    return CachedPageMetrics(totalPages: total, pagesToSync: total, isApproximate: true)
                }
            }

            return CachedPageMetrics(totalPages: total, pagesToSync: total, isApproximate: true)
        }

        if ext == "pdf" {
            guard let pdfDoc = PDFDocument(url: fileURL) else {
                return CachedPageMetrics(totalPages: nil, pagesToSync: nil, isApproximate: false)
            }
            let rawPageCount = pdfDoc.pageCount
            guard rawPageCount > 0 else {
                return CachedPageMetrics(totalPages: nil, pagesToSync: nil, isApproximate: false)
            }

            let effectivePages: Int
            if pagesMode == "annotated_only", let companionMarkPath {
                let markPages = extractAnnotatedPageNumbers(atMarkPath: companionMarkPath)
                var annotated = markPages
                for idx in 0..<rawPageCount {
                    if let page = pdfDoc.page(at: idx), !page.annotations.isEmpty {
                        annotated.insert(idx + 1)
                    }
                }
                effectivePages = annotated.isEmpty ? rawPageCount : annotated.count
            } else {
                effectivePages = rawPageCount
            }

            let approx = (status == .modified && isIncrementalProvider)
            return CachedPageMetrics(totalPages: effectivePages, pagesToSync: effectivePages, isApproximate: approx)
        }

        if ext == "mark" {
            let markPages = extractAnnotatedPageNumbers(atMarkPath: fileURL.path)
            guard !markPages.isEmpty else {
                return CachedPageMetrics(totalPages: nil, pagesToSync: nil, isApproximate: false)
            }
            let approx = (status == .modified && isIncrementalProvider)
            return CachedPageMetrics(totalPages: markPages.count, pagesToSync: markPages.count, isApproximate: approx)
        }

        return CachedPageMetrics(totalPages: nil, pagesToSync: nil, isApproximate: false)
    }

    private static func countChangedFingerprints(current: [String], cached: [String]) -> Int {
        var counts: [String: Int] = [:]
        for fp in cached {
            counts[fp, default: 0] += 1
        }
        var changed = 0
        for fp in current {
            if let available = counts[fp], available > 0 {
                counts[fp] = available - 1
            } else {
                changed += 1
            }
        }
        return changed
    }

    private static func extractAnnotatedPageNumbers(atMarkPath markPath: String) -> Set<Int> {
        guard let fileAttrs = try? FileManager.default.attributesOfItem(atPath: markPath),
              let fileSizeNum = fileAttrs[.size] as? NSNumber
        else {
            return []
        }
        let fileSize = fileSizeNum.int64Value
        guard fileSize >= 8,
              let handle = FileHandle(forReadingAtPath: markPath)
        else {
            return []
        }
        defer { try? handle.close() }

        do {
            try handle.seek(toOffset: UInt64(fileSize - 4))
            let footerAddrData = try handle.read(upToCount: 4) ?? Data()
            guard footerAddrData.count == 4 else { return [] }
            let footerAddress = Int64(readUInt32LE(footerAddrData))
            let footer = parseMetadataBlock(handle: handle, address: footerAddress, fileSize: fileSize)
            var pages = Set<Int>()
            for key in footer.keys where key.hasPrefix("PAGE") {
                let suffix = String(key.dropFirst(4))
                if let pageNum = Int(suffix), pageNum >= 1 {
                    pages.insert(pageNum)
                }
            }
            return pages
        } catch {
            return []
        }
    }

    // MARK: - Binary Supernote Metadata Helpers

    private static func readUInt32LE(_ data: Data) -> UInt32 {
        let b0 = UInt32(data[data.startIndex])
        let b1 = UInt32(data[data.startIndex + 1]) << 8
        let b2 = UInt32(data[data.startIndex + 2]) << 16
        let b3 = UInt32(data[data.startIndex + 3]) << 24
        return b0 | b1 | b2 | b3
    }

    private static func readRawBlock(handle: FileHandle, address: Int64, fileSize: Int64) -> Data {
        guard address > 0, address + 4 <= fileSize else { return Data() }
        do {
            try handle.seek(toOffset: UInt64(address))
            let lenData = try handle.read(upToCount: 4) ?? Data()
            guard lenData.count == 4 else { return Data() }
            let blockLength = Int64(readUInt32LE(lenData))
            guard blockLength >= 0, address + 4 + blockLength <= fileSize else { return Data() }
            if blockLength == 0 { return Data() }
            return (try handle.read(upToCount: Int(blockLength))) ?? Data()
        } catch {
            return Data()
        }
    }

    private static func parseMetadataBlock(handle: FileHandle, address: Int64, fileSize: Int64) -> [String: [String]] {
        let raw = readRawBlock(handle: handle, address: address, fileSize: fileSize)
        guard !raw.isEmpty else { return [:] }
        let text = String(decoding: raw, as: UTF8.self)

        var result: [String: [String]] = [:]
        var cursor = text.startIndex

        while cursor < text.endIndex {
            guard let openIdx = text[cursor...].firstIndex(of: "<") else { break }
            let afterOpen = text.index(after: openIdx)
            guard afterOpen < text.endIndex else { break }
            guard let closeIdx = text[afterOpen...].firstIndex(of: ">") else { break }

            let segment = text[afterOpen..<closeIdx]
            if segment.contains("\n") || segment.contains("\r") {
                cursor = afterOpen
                continue
            }

            if let colonIdx = segment.firstIndex(of: ":"), colonIdx > segment.startIndex {
                let key = String(segment[..<colonIdx])
                if !key.contains("<") && !key.contains(">") {
                    let valueStart = segment.index(after: colonIdx)
                    let value = String(segment[valueStart...])
                    result[key, default: []].append(value)
                    cursor = text.index(after: closeIdx)
                    continue
                }
            }

            cursor = afterOpen
        }

        return result
    }

    private static func extractOrderedPageAddresses(from footer: [String: [String]]) -> [Int64] {
        var numbered: [(Int, Int64)] = []
        for (key, values) in footer where key.hasPrefix("PAGE") && key.count > 4 {
            let suffix = String(key.dropFirst(4))
            if suffix.allSatisfy(\.isASCII) && suffix.allSatisfy(\.isNumber),
               let pageIndex = Int(suffix) {
                let addr = parseInt64(values)
                if addr > 0 {
                    numbered.append((pageIndex, addr))
                }
            }
        }
        if !numbered.isEmpty {
            return numbered.sorted { $0.0 < $1.0 }.map(\.1)
        }
        if let rawPages = footer["PAGE"] {
            return rawPages.compactMap { raw in
                let val = Int64(raw.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                return val > 0 ? val : nil
            }
        }
        return []
    }

    private static func firstParam(_ params: [String: [String]], key: String) -> String {
        params[key]?.first ?? ""
    }

    private static func parseInt64(_ values: [String]?) -> Int64 {
        guard let raw = values?.first?.trimmingCharacters(in: .whitespacesAndNewlines),
              let val = Int64(raw)
        else {
            return 0
        }
        return val
    }

    // MARK: - Existing State / Cache / Destination Helpers

    private static func fileStatSignature(atPath path: String) -> String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else {
            return "missing"
        }
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        return "\(mtime):\(size)"
    }

    private static func loadPageCacheDictionary(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return nil
        }
        return json
    }

    private static func loadProcessedState(for notebook: NotebookConfig) -> [String: String] {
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

    private static func companionMarkPath(forPDFURL pdfURL: URL) -> String? {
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

    private static func companionPDFPath(forMarkURL markURL: URL) -> URL {
        let dirURL = markURL.deletingLastPathComponent()
        let filename = markURL.lastPathComponent
        if filename.lowercased().hasSuffix(".pdf.mark") {
            let pdfName = String(filename.dropLast(5))
            return dirURL.appendingPathComponent(pdfName).resolvingSymlinksInPath()
        }
        let stem = markURL.deletingPathExtension().lastPathComponent
        return dirURL.appendingPathComponent("\(stem).pdf").resolvingSymlinksInPath()
    }

    private static func matchesRecordedStat(atPath path: String, recordedMtimeNs: Int64, recordedSize: Int64) -> Bool {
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

    private static func isFileModified(
        atPath path: String,
        companionMarkPath: String? = nil,
        recordedSignature: String,
        pagesMode: String,
        colorMode: String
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
            if String(parts[4]) != pagesMode || String(parts[5]) != colorMode {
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
            if String(parts[2]) != pagesMode || String(parts[3]) != colorMode {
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

    static func pageCacheDirectoryURL(forNoteURL noteURL: URL) -> URL {
        let resolvedPath = noteURL.resolvingSymlinksInPath().standardizedFileURL.path
        let digest = SHA256.hash(data: Data(resolvedPath.utf8))
        let hexPrefix = digest.compactMap { String(format: "%02x", $0) }.joined().prefix(12)
        let stemSlug = slugifyCacheStem(noteURL.deletingPathExtension().lastPathComponent)
        let cacheID = "\(stemSlug)-\(hexPrefix)"

        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Supernote Obsidian Sync/page_cache")
            .appendingPathComponent(cacheID)
    }

    private static func pageCacheFileURL(forNoteURL noteURL: URL) -> URL {
        pageCacheDirectoryURL(forNoteURL: noteURL).appendingPathComponent("cache.json")
    }

    private static func loadCustomDestinationOverrides(
        forNoteURL noteURL: URL
    ) -> (customName: String?, customFolder: String?, regionCount: Int) {
        let editRegionsURL = pageCacheDirectoryURL(forNoteURL: noteURL)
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

    private static func expectedObsidianMarkdownExists(
        forNoteURL noteURL: URL,
        sourceRootURL: URL,
        notebook: NotebookConfig,
        vaultDir: String
    ) -> Bool {
        let overrides = loadCustomDestinationOverrides(forNoteURL: noteURL)
        guard let mdURL = VaultPathResolver.resolveMarkdownURL(
            noteURL: noteURL,
            sourceRootURL: sourceRootURL,
            notebookFolder: notebook.obsidian_note_folder,
            customNoteName: overrides.customName,
            customFolder: overrides.customFolder,
            defaultVaultDir: vaultDir
        ) else {
            return false
        }
        return FileManager.default.fileExists(atPath: mdURL.path)
    }
}

// MARK: - Tree Conformance & Session State

extension NoteFileMenuItem: PopoverTreeFileRepresentable {
    var isPending: Bool {
        status != .synced
    }
}

@MainActor
final class PopoverSessionState: ObservableObject {
    static let shared = PopoverSessionState()

    @Published var expandedFolderIDs: Set<UUID> = []
    @Published var expandedSubfolderIDs: Set<String> = []
    @Published var showSyncedByFolderID: Set<UUID> = []
    @Published var hasInitializedExpansion: Bool = false

    private init() {}
}

private struct PopoverSurfaceBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            VisualEffectBackground(material: .menu, blendingMode: .behindWindow)
            Color(nsColor: .windowBackgroundColor)
                .opacity(colorScheme == .light ? 0.78 : 0.44)
        }
    }
}

// MARK: - Menu Bar Popover

struct MenuBarPopoverView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = SettingsViewModel()
    @ObservedObject private var runner = CommandRunner.shared
    @ObservedObject private var sessionState = PopoverSessionState.shared

    @State private var filesByFolderID: [UUID: [NoteFileMenuItem]] = [:]
    @State private var selectedFilePaths: Set<String> = []

    private var allPendingFiles: [NoteFileMenuItem] {
        model.notebooks.flatMap { notebook in
            (filesByFolderID[notebook.id] ?? []).filter { $0.status != .synced }
        }
    }

    private var selectedPendingFiles: [NoteFileMenuItem] {
        allPendingFiles.filter { selectedFilePaths.contains($0.path) }
    }

    private var popoverHeight: CGFloat {
        model.notebooks.isEmpty ? 260 : 470
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            primaryActionSection
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            SettingsHairline()
            folderListSection
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            SettingsHairline()
            footerBar
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
        }
        .frame(width: 376, height: popoverHeight)
        .background(
            PopoverSurfaceBackground()
                .ignoresSafeArea()
        )
        .onAppear {
            model.reloadIfChanged()
            refreshScannedFiles(initializeExpansion: !sessionState.hasInitializedExpansion, clearSelection: false)
        }
        .onChange(of: runner.fileListRefreshToken) { _, _ in
            refreshScannedFiles(initializeExpansion: false, clearSelection: false)
        }
        .onChange(of: runner.isSyncing) { wasSyncing, isSyncingNow in
            if wasSyncing && !isSyncingNow {
                selectedFilePaths.removeAll()
                refreshScannedFiles(initializeExpansion: false, clearSelection: true)
            }
        }
        .onChange(of: runner.isRefreshingFiles) { wasRefreshing, isRefreshingNow in
            if wasRefreshing && !isRefreshingNow {
                refreshScannedFiles(initializeExpansion: false, clearSelection: false)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .supsidianSettingsDidChange)) { _ in
            model.load()
            refreshScannedFiles(initializeExpansion: true, clearSelection: false)
        }
    }

    private func refreshScannedFiles(initializeExpansion: Bool, clearSelection: Bool) {
        var updated: [UUID: [NoteFileMenuItem]] = [:]
        var validPendingPaths = Set<String>()

        for notebook in model.notebooks {
            let scanned = MenuNoteFileScanner.scanFiles(for: notebook, model: model)
            updated[notebook.id] = scanned
            for item in scanned where item.status != .synced {
                validPendingPaths.insert(item.path)
            }
        }
        filesByFolderID = updated

        if clearSelection {
            selectedFilePaths.removeAll()
        } else {
            selectedFilePaths = selectedFilePaths.intersection(validPendingPaths)
        }

        if initializeExpansion {
            var expanded: Set<UUID> = []
            for notebook in model.notebooks {
                let pending = (updated[notebook.id] ?? []).filter { $0.status != .synced }
                if !pending.isEmpty {
                    expanded.insert(notebook.id)
                }
            }
            if expanded.isEmpty, let first = model.notebooks.first {
                expanded.insert(first.id)
            }
            sessionState.expandedFolderIDs = expanded
            sessionState.hasInitializedExpansion = true
        }
    }

    private func aggregatePages(for items: [NoteFileMenuItem]) -> (total: Int, knownCount: Int, hasApproximate: Bool) {
        var total = 0
        var known = 0
        var hasApprox = false
        for item in items {
            if let pages = item.pagesToSync ?? item.totalPages, pages > 0 {
                total += pages
                known += 1
                if item.status == .modified && item.isPageCountApproximate {
                    hasApprox = true
                }
            } else {
                hasApprox = true
            }
        }
        return (total, known, hasApprox)
    }

    private func dismissPopoverAndPerform(_ action: @escaping () -> Void) {
        dismiss()
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            action()
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: DS.Spacing.xs) {
            headerStatusIndicator

            Spacer()

            PopoverHeaderIconButton(
                systemName: "gearshape",
                helpText: "Settings (⌘,)",
                isDisabled: false
            ) {
                dismissPopoverAndPerform {
                    SettingsWindowController.shared.show()
                }
            }
            .keyboardShortcut(",", modifiers: .command)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var headerStatusIndicator: some View {
        if runner.isSyncing {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                if let fraction = runner.syncFractionCompleted {
                    Text("Syncing \(Int((fraction * 100).rounded()))%")
                        .font(.system(size: 12.5, weight: .semibold))
                } else {
                    Text("Syncing…")
                        .font(.system(size: 12.5, weight: .semibold))
                }
            }
        } else if runner.isRefreshingFiles {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text("Refreshing…")
                    .font(.system(size: 12.5, weight: .semibold))
            }
        } else if model.setupReady {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 7, height: 7)
                Text("Ready")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
            }
        } else {
            Button {
                dismissPopoverAndPerform {
                    OnboardingWizardWindowController.shared.show()
                }
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 7, height: 7)
                    Text("Setup Required")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                }
            }
            .buttonStyle(.plain)
            .help("Open Setup")
        }
    }

    // MARK: - Primary Action

    private var refreshStatusRow: some View {
        HStack(spacing: 8) {
            if runner.isRefreshingFiles {
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Refreshing Supernote…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                Text(Self.formattedLastRefreshLabel(runner.lastSupernoteRefreshAt))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 8)

            PopoverSecondaryRefreshButton(
                isDisabled: runner.isSyncing || runner.isRefreshingFiles
            ) {
                let currentModel = SettingsViewModel()
                CommandRunner.shared.refreshFilesFromSupernotePartner(model: currentModel)
            }
        }
    }

    private static let refreshTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let refreshDateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d HH:mm"
        return formatter
    }()

    static func formattedLastRefreshLabel(
        _ date: Date?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        guard let date else {
            return "Not refreshed yet"
        }

        if calendar.isDate(date, inSameDayAs: now) {
            return "Checked \(refreshTimeFormatter.string(from: date))"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "Checked Yesterday \(refreshTimeFormatter.string(from: date))"
        }
        return "Checked \(refreshDateTimeFormatter.string(from: date))"
    }

    private var primaryActionSection: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            refreshStatusRow

            if runner.isSyncing {
                VStack(alignment: .leading, spacing: 5) {
                    if let fraction = runner.syncFractionCompleted {
                        ProgressView(value: fraction, total: 1.0)
                            .progressViewStyle(.linear)
                    } else {
                        ProgressView()
                            .progressViewStyle(.linear)
                    }

                    if !runner.syncStageSummary.isEmpty {
                        Text(runner.syncStageSummary)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    if !runner.syncContextSummary.isEmpty {
                        Text(runner.syncContextSummary)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .padding(.vertical, 4)
            } else if !model.setupReady {
                Button {
                    dismissPopoverAndPerform {
                        OnboardingWizardWindowController.shared.show()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.seal.fill")
                        Text("Complete Setup…")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else if !selectedPendingFiles.isEmpty {
                let selectedCount = selectedPendingFiles.count
                let agg = aggregatePages(for: selectedPendingFiles)
                let buttonTitle = primaryButtonTitle(
                    prefix: "Sync Selected",
                    itemCount: selectedCount,
                    singularNoun: "file",
                    pluralNoun: "files",
                    aggregate: agg
                )

                HStack(spacing: 8) {
                    Button {
                        let currentModel = SettingsViewModel()
                        let paths = selectedPendingFiles.map(\.path)
                        if currentModel.setupReady {
                            CommandRunner.shared.runSyncSelectedFiles(model: currentModel, filePaths: paths)
                        } else {
                            dismissPopoverAndPerform {
                                OnboardingWizardWindowController.shared.show()
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 12, weight: .semibold))
                            Text(buttonTitle)
                                .font(.system(size: 12.5, weight: .semibold))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(runner.isSyncing || runner.isRefreshingFiles)

                    Button("Clear") {
                        selectedFilePaths.removeAll()
                    }
                    .controlSize(.large)
                    .help("Clear file selection")
                }
            } else {
                let pending = allPendingFiles
                let agg = aggregatePages(for: pending)
                let buttonTitle = pending.isEmpty
                    ? "Sync All"
                    : primaryButtonTitle(
                        prefix: "Sync All",
                        itemCount: pending.count,
                        singularNoun: "change",
                        pluralNoun: "changes",
                        aggregate: agg
                    )

                Button {
                    let currentModel = SettingsViewModel()
                    if currentModel.setupReady {
                        CommandRunner.shared.runSyncNow(model: currentModel)
                    } else {
                        dismissPopoverAndPerform {
                            OnboardingWizardWindowController.shared.show()
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 12, weight: .semibold))
                        Text(buttonTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(runner.isSyncing || runner.isRefreshingFiles)
            }

            if !runner.isSyncing && !runner.lastSyncSummary.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: runner.lastSyncFailed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(runner.lastSyncFailed ? .red : .green)

                    Text(runner.lastSyncSummary)
                        .font(.system(size: 11))
                        .foregroundStyle(runner.lastSyncFailed ? .red : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 4)

                    if runner.lastSyncFailed {
                        Button("Details") {
                            dismissPopoverAndPerform {
                                runner.showLastSyncDetails()
                            }
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11, weight: .medium))
                    }
                }
                .padding(.top, 1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    private func primaryButtonTitle(
        prefix: String,
        itemCount: Int,
        singularNoun: String,
        pluralNoun: String,
        aggregate: (total: Int, knownCount: Int, hasApproximate: Bool)
    ) -> String {
        let countLabel = "\(itemCount) \(itemCount == 1 ? singularNoun : pluralNoun)"
        guard aggregate.total > 0 && aggregate.knownCount > 0 else {
            return "\(prefix) (\(countLabel))"
        }
        let pageNoun = aggregate.total == 1 ? "page" : "pages"
        let approxPrefix = (aggregate.hasApproximate || aggregate.knownCount < itemCount) ? "~" : ""
        return "\(prefix) (\(countLabel) · \(approxPrefix)\(aggregate.total) \(pageNoun))"
    }

    // MARK: - Inline Folder & File List

    @ViewBuilder
    private var folderListSection: some View {
        if model.notebooks.isEmpty {
            VStack(spacing: DS.Spacing.xs) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
                Text("No Supernote folders configured")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Button("Open Setup…") {
                    dismissPopoverAndPerform {
                        OnboardingWizardWindowController.shared.show()
                    }
                }
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 14)
        } else {
            ScrollView(.vertical, showsIndicators: true) {
                folderListBody
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var folderListBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(model.notebooks) { notebook in
                folderSection(for: notebook)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 8)
    }

    @ViewBuilder
    private func folderSection(for notebook: NotebookConfig) -> some View {
        let folderName = notebook.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Unnamed Folder"
            : notebook.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let files = filesByFolderID[notebook.id] ?? []
        let tree = PopoverFolderTreeBuilder.build(notebookID: notebook.id, files: files)
        let isExpanded = sessionState.expandedFolderIDs.contains(notebook.id)
        let showingSynced = sessionState.showSyncedByFolderID.contains(notebook.id)
        let includeSyncedInTree = showingSynced || tree.pendingCount == 0
        let visibleSubfolders = tree.visibleSubfolders(includeSynced: includeSyncedInTree)
        let visibleDirectFiles = tree.visibleDirectFiles(includeSynced: showingSynced)
        let selectionState = tree.selectionState(selectedPaths: selectedFilePaths)

        VStack(alignment: .leading, spacing: 3) {
            PopoverFolderHeaderRow(
                folderName: folderName,
                pendingCount: tree.pendingCount,
                totalCount: tree.totalCount,
                isExpanded: isExpanded,
                selectionState: selectionState,
                hasPendingFiles: tree.pendingCount > 0,
                isSyncDisabled: runner.isSyncing || runner.isRefreshingFiles || !model.setupReady,
                onToggleSelectFolder: {
                    selectedFilePaths = tree.toggledSelection(selectedPaths: selectedFilePaths)
                },
                onToggleExpand: {
                    if isExpanded {
                        sessionState.expandedFolderIDs.remove(notebook.id)
                    } else {
                        sessionState.expandedFolderIDs.insert(notebook.id)
                    }
                },
                onSyncFolder: {
                    let currentModel = SettingsViewModel()
                    if currentModel.setupReady {
                        CommandRunner.shared.runSyncNow(model: currentModel, folderName: folderName)
                    } else {
                        dismissPopoverAndPerform {
                            OnboardingWizardWindowController.shared.show()
                        }
                    }
                }
            )

            if isExpanded {
                VStack(alignment: .leading, spacing: 2) {
                    if tree.totalCount == 0 {
                        Text("No notes found in folder")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 30)
                            .padding(.vertical, 5)
                    } else {
                        ForEach(visibleSubfolders) { subfolder in
                            PopoverSubfolderBranchView(
                                node: subfolder,
                                folderName: folderName,
                                includeSynced: includeSyncedInTree,
                                showSyncedWhenNoPending: tree.pendingCount == 0,
                                isActionDisabled: runner.isSyncing || runner.isRefreshingFiles || !model.setupReady,
                                selectedFilePaths: $selectedFilePaths,
                                expandedSubfolderIDs: $sessionState.expandedSubfolderIDs,
                                onSyncSubfolder: { targetPaths in
                                    let currentModel = SettingsViewModel()
                                    if currentModel.setupReady {
                                        CommandRunner.shared.runSyncSelectedFiles(model: currentModel, filePaths: targetPaths)
                                    } else {
                                        dismissPopoverAndPerform {
                                            OnboardingWizardWindowController.shared.show()
                                        }
                                    }
                                },
                                onSyncFile: { file in
                                    syncSingleFile(file, folderName: folderName)
                                },
                                onEditRegions: { file in
                                    openEditRegions(for: file, folderName: folderName)
                                }
                            )
                        }

                        ForEach(visibleDirectFiles) { file in
                            fileRow(file, folderName: folderName, depth: 0)
                        }

                        if tree.pendingCount > 0 && tree.syncedCount > 0 {
                            Button {
                                if showingSynced {
                                    sessionState.showSyncedByFolderID.remove(notebook.id)
                                } else {
                                    sessionState.showSyncedByFolderID.insert(notebook.id)
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: showingSynced ? "chevron.down" : "chevron.right")
                                        .font(.system(size: 9, weight: .semibold))
                                    Text(
                                        showingSynced
                                            ? "Hide \(tree.syncedCount) synced"
                                            : "Show \(tree.syncedCount) synced"
                                    )
                                    .font(.system(size: 11, weight: .medium))
                                }
                                .foregroundStyle(.secondary)
                                .padding(.leading, 30)
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func syncSingleFile(_ file: NoteFileMenuItem, folderName: String) {
        let currentModel = SettingsViewModel()
        if currentModel.setupReady {
            CommandRunner.shared.runSyncNow(
                model: currentModel,
                folderName: folderName,
                noteFilePath: file.path
            )
        } else {
            dismissPopoverAndPerform {
                OnboardingWizardWindowController.shared.show()
            }
        }
    }

    private func openEditRegions(for file: NoteFileMenuItem, folderName: String) {
        let currentModel = SettingsViewModel()
        dismissPopoverAndPerform {
            if currentModel.setupReady {
                SyncEditWindowController.shared.open(
                    noteFilePath: file.path,
                    folderName: folderName
                )
            } else {
                OnboardingWizardWindowController.shared.show()
            }
        }
    }

    private func fileRow(_ file: NoteFileMenuItem, folderName: String, depth: Int = 0) -> some View {
        let isPending = file.status != .synced
        let isSelected = isPending && selectedFilePaths.contains(file.path)

        return PopoverFileRow(
            file: file,
            depth: depth,
            isSelectable: isPending,
            isSelected: isSelected,
            isActionDisabled: runner.isSyncing || !model.setupReady,
            onToggleSelect: {
                guard isPending else { return }
                if selectedFilePaths.contains(file.path) {
                    selectedFilePaths.remove(file.path)
                } else {
                    selectedFilePaths.insert(file.path)
                }
            },
            onSyncFile: {
                syncSingleFile(file, folderName: folderName)
            },
            onEditRegions: {
                openEditRegions(for: file, folderName: folderName)
            }
        )
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 4) {
            PopoverFooterButton(title: "Check for Updates", systemImage: "arrow.down.circle") {
                dismissPopoverAndPerform {
                    UpdateWindowController.shared.showAndCheck()
                }
            }

            PopoverFooterButton(title: "Diagnostics", systemImage: "stethoscope") {
                dismissPopoverAndPerform {
                    CommandRunner.shared.runAndShow(["--diagnose"], title: "Diagnostics")
                }
            }

            Spacer()

            PopoverFooterButton(title: "Quit", systemImage: nil) {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

// MARK: - Popover Subcomponents

private struct PopoverSecondaryRefreshButton: View {
    let isDisabled: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10.5, weight: .semibold))
                Text("Refresh")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(isDisabled ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(isHovered && !isDisabled ? 0.13 : 0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: DS.hairline)
            )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
        .help("Refresh files from Supernote Partner")
    }
}

private struct PopoverHeaderIconButton: View {
    let systemName: String
    let helpText: String
    let isDisabled: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isDisabled ? AnyShapeStyle(.tertiary) : (isHovered ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)))
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .fill(isHovered && !isDisabled ? Color.accentColor : Color.primary.opacity(0.06))
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

private struct PopoverActionIconButton: View {
    let systemName: String
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(isHovered ? Color.white : Color.primary)
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovered ? Color.accentColor : Color.primary.opacity(0.10))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(
                            isHovered ? Color.clear : Color(nsColor: .separatorColor).opacity(0.55),
                            lineWidth: DS.hairline
                        )
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

private struct PopoverNeutralPill<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .foregroundStyle(.primary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(0.10))
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: DS.hairline)
            )
    }
}

private struct PopoverFolderHeaderRow: View {
    let folderName: String
    let pendingCount: Int
    let totalCount: Int
    let isExpanded: Bool
    let selectionState: FolderSelectionState
    let hasPendingFiles: Bool
    let isSyncDisabled: Bool
    let onToggleSelectFolder: () -> Void
    let onToggleExpand: () -> Void
    let onSyncFolder: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            if hasPendingFiles {
                Button(action: onToggleSelectFolder) {
                    Image(systemName: selectionState.systemImage)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(selectionState.isActive ? Color.accentColor : Color.secondary)
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .help(selectionState == .all ? "Deselect all in \(folderName)" : "Select all pending in \(folderName)")
            }

            Button(action: onToggleExpand) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 12)

                    Image(systemName: "folder.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)

                    Text(folderName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isHovered && !isSyncDisabled {
                PopoverActionIconButton(
                    systemName: "arrow.triangle.2.circlepath",
                    helpText: "Sync \(folderName)",
                    action: onSyncFolder
                )
            }

            if pendingCount > 0 {
                PopoverNeutralPill {
                    Text("\(pendingCount)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                }
            } else if totalCount > 0 {
                Image(systemName: "checkmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.065) : Color.clear)
        )
        .onHover { isHovered = $0 }
    }
}

private struct PopoverSubfolderBranchView: View {
    let node: PopoverSubfolderNode<NoteFileMenuItem>
    let folderName: String
    let includeSynced: Bool
    let showSyncedWhenNoPending: Bool
    let isActionDisabled: Bool
    @Binding var selectedFilePaths: Set<String>
    @Binding var expandedSubfolderIDs: Set<String>
    let onSyncSubfolder: ([String]) -> Void
    let onSyncFile: (NoteFileMenuItem) -> Void
    let onEditRegions: (NoteFileMenuItem) -> Void

    private var isExpanded: Bool {
        expandedSubfolderIDs.contains(node.id)
    }

    private var selectionState: FolderSelectionState {
        node.selectionState(selectedPaths: selectedFilePaths)
    }

    var body: some View {
        let childSubfolders = node.visibleSubfolders(includeSynced: includeSynced)
        let childFiles = node.visibleDirectFiles(
            includeSynced: includeSynced,
            showSyncedWhenNoPending: showSyncedWhenNoPending
        )

        VStack(alignment: .leading, spacing: 2) {
            PopoverSubfolderHeaderRow(
                subfolderName: node.name,
                depth: node.depth,
                pendingCount: node.pendingCount,
                totalCount: node.totalCount,
                isExpanded: isExpanded,
                selectionState: selectionState,
                hasPendingFiles: node.pendingCount > 0,
                isSyncDisabled: isActionDisabled,
                onToggleSelectSubfolder: {
                    selectedFilePaths = node.toggledSelection(selectedPaths: selectedFilePaths)
                },
                onToggleExpand: {
                    if isExpanded {
                        expandedSubfolderIDs.remove(node.id)
                    } else {
                        expandedSubfolderIDs.insert(node.id)
                    }
                },
                onSyncSubfolder: {
                    let targetPaths = node.pendingCount > 0
                        ? node.allPendingFiles.map(\.path)
                        : node.allFiles.map(\.path)
                    if !targetPaths.isEmpty {
                        onSyncSubfolder(targetPaths)
                    }
                }
            )

            if isExpanded {
                ForEach(childSubfolders) { child in
                    PopoverSubfolderBranchView(
                        node: child,
                        folderName: folderName,
                        includeSynced: includeSynced,
                        showSyncedWhenNoPending: showSyncedWhenNoPending,
                        isActionDisabled: isActionDisabled,
                        selectedFilePaths: $selectedFilePaths,
                        expandedSubfolderIDs: $expandedSubfolderIDs,
                        onSyncSubfolder: onSyncSubfolder,
                        onSyncFile: onSyncFile,
                        onEditRegions: onEditRegions
                    )
                }

                ForEach(childFiles) { file in
                    let isPending = file.isPending
                    let isSelected = isPending && selectedFilePaths.contains(file.path)
                    PopoverFileRow(
                        file: file,
                        depth: node.depth,
                        isSelectable: isPending,
                        isSelected: isSelected,
                        isActionDisabled: isActionDisabled,
                        onToggleSelect: {
                            guard isPending else { return }
                            if selectedFilePaths.contains(file.path) {
                                selectedFilePaths.remove(file.path)
                            } else {
                                selectedFilePaths.insert(file.path)
                            }
                        },
                        onSyncFile: { onSyncFile(file) },
                        onEditRegions: { onEditRegions(file) }
                    )
                }
            }
        }
    }
}

private struct PopoverSubfolderHeaderRow: View {
    let subfolderName: String
    let depth: Int
    let pendingCount: Int
    let totalCount: Int
    let isExpanded: Bool
    let selectionState: FolderSelectionState
    let hasPendingFiles: Bool
    let isSyncDisabled: Bool
    let onToggleSelectSubfolder: () -> Void
    let onToggleExpand: () -> Void
    let onSyncSubfolder: () -> Void

    @State private var isHovered = false

    private var leadingIndent: CGFloat {
        let clampedDepth = max(1, min(depth, 3))
        return 24 + CGFloat(clampedDepth - 1) * 13
    }

    var body: some View {
        HStack(spacing: 6) {
            if hasPendingFiles {
                Button(action: onToggleSelectSubfolder) {
                    Image(systemName: selectionState.systemImage)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(selectionState.isActive ? Color.accentColor : Color.secondary)
                        .frame(width: 15, height: 15)
                }
                .buttonStyle(.plain)
                .help(selectionState == .all ? "Deselect all in \(subfolderName)" : "Select all pending in \(subfolderName)")
            } else {
                Spacer()
                    .frame(width: 15, height: 15)
            }

            Button(action: onToggleExpand) {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 11)

                    Image(systemName: isExpanded ? "folder.fill" : "folder")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)

                    Text(subfolderName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(pendingCount > 0 ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isHovered && !isSyncDisabled && totalCount > 0 {
                PopoverActionIconButton(
                    systemName: "arrow.triangle.2.circlepath",
                    helpText: "Sync \(subfolderName)",
                    action: onSyncSubfolder
                )
            }

            if pendingCount > 0 {
                PopoverNeutralPill {
                    Text("\(pendingCount)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                }
            } else if totalCount > 0 {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
            }
        }
        .padding(.leading, leadingIndent)
        .padding(.trailing, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.06) : Color.clear)
        )
        .onHover { isHovered = $0 }
    }
}

private struct PopoverFileRow: View {
    let file: NoteFileMenuItem
    var depth: Int = 0
    let isSelectable: Bool
    let isSelected: Bool
    let isActionDisabled: Bool
    let onToggleSelect: () -> Void
    let onSyncFile: () -> Void
    let onEditRegions: () -> Void

    @State private var isHovered = false

    private var statusDotColor: Color {
        switch file.status {
        case .new: return .green
        case .modified: return .orange
        case .synced: return .secondary.opacity(0.6)
        }
    }

    private var statusLabel: String {
        switch file.status {
        case .new: return "New"
        case .modified: return "Modified"
        case .synced: return "Synced"
        }
    }

    private var subtitleText: String {
        if let pageText = file.pageStatusText {
            return "\(statusLabel) · \(pageText)"
        }
        return statusLabel
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Button(action: onToggleSelect) {
                HStack(alignment: .top, spacing: 8) {
                    if isSelectable {
                        Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                            .frame(width: 16, height: 16)
                            .padding(.top, 1)
                    } else {
                        Spacer()
                            .frame(width: 16, height: 16)
                    }

                    Image(systemName: file.systemImageName)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 16)
                        .padding(.top, 1)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.fileName)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(file.status == .synced ? .secondary : .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        HStack(spacing: 5) {
                            Circle()
                                .fill(statusDotColor)
                                .frame(width: 6, height: 6)

                            Text(subtitleText)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(file.relativeLabel)

            if isHovered && !isActionDisabled {
                HStack(spacing: 4) {
                    PopoverActionIconButton(
                        systemName: "crop",
                        helpText: file.syncEditMenuLabel,
                        action: onEditRegions
                    )

                    PopoverActionIconButton(
                        systemName: "arrow.triangle.2.circlepath",
                        helpText: "Sync Now",
                        action: onSyncFile
                    )
                }
            } else if file.savedEditRegionCount > 0 || file.hasCustomDestination {
                PopoverNeutralPill {
                    HStack(spacing: 3) {
                        Image(systemName: "crop")
                            .font(.system(size: 9.5, weight: .semibold))
                        if file.savedEditRegionCount > 0 {
                            Text("\(file.savedEditRegionCount)")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                        }
                    }
                }
                .help(file.syncEditMenuLabel)
            }
        }
        .padding(.leading, 26 + CGFloat(min(max(depth, 0), 3)) * 13)
        .padding(.trailing, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .fill(
                    isSelected
                        ? Color.accentColor.opacity(0.09)
                        : (isHovered ? Color.primary.opacity(0.06) : Color.clear)
                )
        )
        .onHover { isHovered = $0 }
    }
}

private struct PopoverFooterButton: View {
    let title: String
    let systemImage: String?
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 11))
                }
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(isHovered ? Color.primary : Color.primary.opacity(0.80))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.10) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
