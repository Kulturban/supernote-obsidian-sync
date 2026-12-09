import Foundation
import AppKit
import Combine
import CryptoKit

// MARK: - Release & Backend Models

struct GitHubReleaseInfo: Equatable {
    let tagName: String
    let version: SemanticVersion
    let releaseTitle: String
    let releaseNotes: String
    let htmlURL: URL
    let publishedAt: String
    let zipAssetName: String
    let zipDownloadURL: URL
    let zipSizeBytes: Int64
    let checksumAssetName: String?
    let checksumDownloadURL: URL?

    var hasVerifiedChecksumAsset: Bool {
        checksumDownloadURL != nil && UpdateSecurityValidator.isAllowedGitHubAssetURL(zipDownloadURL)
    }
}

enum BackendInstallMode: Equatable {
    case homebrew(brewPath: String)
    case editableGitCheckout(repoDir: URL)
    case venvPackage(pipPath: URL)
    case unknown(cliPath: String)

    var displayName: String {
        switch self {
        case .homebrew:
            return "Homebrew Formula"
        case .editableGitCheckout(let repoDir):
            return "Developer Git Checkout (\(repoDir.lastPathComponent))"
        case .venvPackage:
            return "Python Virtual Environment (.venv)"
        case .unknown:
            return "External CLI"
        }
    }
}

enum UpdateCheckState: Equatable {
    case idle
    case checking
    case upToDate(GitHubReleaseInfo)
    case updateAvailable(GitHubReleaseInfo)
    case downloading(progress: Double?, stage: String)
    case verifying(String)
    case updatingBackend(String)
    case installing(String)
    case manualActionRequired(title: String, message: String, releaseURL: URL, revealAppURL: URL?)
    case failed(title: String, message: String, releaseURL: URL)
}

// MARK: - Strict Redirect & Download Delegate

private final class SecureDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    var onProgress: (@Sendable (Double?) -> Void)?

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let targetURL = request.url,
              targetURL.scheme?.lowercased() == "https",
              UpdateSecurityValidator.isAllowedRedirectHost(targetURL.host)
        else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesExpectedToWrite > 0 {
            let ratio = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
            onProgress?(min(max(ratio, 0.0), 1.0))
        } else {
            onProgress?(nil)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // Handled by async download(from:delegate:) or completion task wrapper
    }
}

// MARK: - GitHub API JSON Decoders

private struct GitHubAssetPayload: Decodable {
    let name: String
    let browser_download_url: String
    let size: Int64?
}

private struct GitHubReleasePayload: Decodable {
    let tag_name: String
    let name: String?
    let body: String?
    let html_url: String?
    let published_at: String?
    let assets: [GitHubAssetPayload]
}

// MARK: - AppUpdateManager

@MainActor
final class AppUpdateManager: ObservableObject {
    static let shared = AppUpdateManager()

    @Published var state: UpdateCheckState = .idle
    @Published var installedCLIVersion: String? = nil
    @Published var backendMode: BackendInstallMode = .unknown(cliPath: "")
    @Published var lastCheckedAt: Date? = nil

    var installedAppVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "0.15.0"
    }

    var installedAppSemanticVersion: SemanticVersion? {
        SemanticVersion(rawValue: installedAppVersion)
    }

    var installedCLISemanticVersion: SemanticVersion? {
        guard let installedCLIVersion else { return nil }
        return SemanticVersion(rawValue: installedCLIVersion)
    }

    var hasVersionDrift: Bool {
        guard let appVer = installedAppSemanticVersion,
              let cliVer = installedCLISemanticVersion
        else {
            return false
        }
        return appVer != cliVer
    }

    private init() {
        Task {
            await refreshEnvironmentStatus()
        }
    }

    func refreshEnvironmentStatus() async {
        let cliPath = CommandRunner.shared.cliPath
        backendMode = await Task.detached(priority: .utility) {
            Self.detectBackendInstallMode(cliPath: cliPath)
        }.value

        installedCLIVersion = await Task.detached(priority: .utility) {
            Self.queryCLIVersion(cliPath: cliPath)
        }.value
    }

    func checkForUpdates() async {
        state = .checking
        await refreshEnvironmentStatus()

        var request = URLRequest(url: UpdateSecurityValidator.latestReleaseAPIURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Supsidian/\(installedAppVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                state = .failed(
                    title: "Invalid Response",
                    message: "Could not read GitHub release metadata.",
                    releaseURL: UpdateSecurityValidator.releasesPageURL
                )
                return
            }

            if http.statusCode == 403 || http.statusCode == 429 {
                state = .failed(
                    title: "GitHub Rate Limit Reached",
                    message: "GitHub API requests are temporarily rate-limited. You can open GitHub Releases directly in your browser.",
                    releaseURL: UpdateSecurityValidator.releasesPageURL
                )
                return
            }

            guard (200..<300).contains(http.statusCode) else {
                state = .failed(
                    title: "Update Check Failed (HTTP \(http.statusCode))",
                    message: "Could not fetch the latest release from GitHub.",
                    releaseURL: UpdateSecurityValidator.releasesPageURL
                )
                return
            }

            let payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
            guard let releaseSemVer = SemanticVersion(rawValue: payload.tag_name) else {
                state = .failed(
                    title: "Unrecognized Release Version",
                    message: "Latest GitHub tag '\(payload.tag_name)' could not be parsed as a version number.",
                    releaseURL: UpdateSecurityValidator.releasesPageURL
                )
                return
            }

            let htmlURL = payload.html_url.flatMap(URL.init(string:)) ?? UpdateSecurityValidator.releasesPageURL
            guard let zipAsset = Self.selectMacOSZipAsset(from: payload.assets),
                  let zipURL = URL(string: zipAsset.browser_download_url)
            else {
                state = .failed(
                    title: "No macOS App Asset Found",
                    message: "Release \(payload.tag_name) does not include a Supsidian macOS .zip archive yet.",
                    releaseURL: htmlURL
                )
                return
            }

            let checksumAsset = Self.selectChecksumAsset(from: payload.assets, zipName: zipAsset.name)
            let checksumURL: URL? = {
                guard let checksumAsset,
                      let url = URL(string: checksumAsset.browser_download_url),
                      UpdateSecurityValidator.isAllowedGitHubAssetURL(url)
                else {
                    return nil
                }
                return url
            }()

            let info = GitHubReleaseInfo(
                tagName: payload.tag_name,
                version: releaseSemVer,
                releaseTitle: payload.name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    ? (payload.name ?? payload.tag_name)
                    : "Supsidian \(releaseSemVer.description)",
                releaseNotes: (payload.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                htmlURL: htmlURL,
                publishedAt: payload.published_at ?? "",
                zipAssetName: zipAsset.name,
                zipDownloadURL: zipURL,
                zipSizeBytes: zipAsset.size ?? 0,
                checksumAssetName: checksumURL != nil ? checksumAsset?.name : nil,
                checksumDownloadURL: checksumURL
            )

            lastCheckedAt = Date()

            if let currentVer = installedAppSemanticVersion, info.version > currentVer {
                state = .updateAvailable(info)
            } else {
                state = .upToDate(info)
            }
        } catch let urlError as URLError where urlError.code == .notConnectedToInternet || urlError.code == .timedOut || urlError.code == .networkConnectionLost {
            state = .failed(
                title: "Unable to Reach GitHub",
                message: "Check your internet connection and try again (\(urlError.localizedDescription)).",
                releaseURL: UpdateSecurityValidator.releasesPageURL
            )
        } catch {
            state = .failed(
                title: "Update Check Failed",
                message: error.localizedDescription,
                releaseURL: UpdateSecurityValidator.releasesPageURL
            )
        }
    }

    func downloadAndInstallUpdate(_ release: GitHubReleaseInfo) async {
        // 1. Strict URL & mandatory checksum enforcement before downloading anything
        guard UpdateSecurityValidator.isAllowedGitHubAssetURL(release.zipDownloadURL),
              let checksumURL = release.checksumDownloadURL,
              UpdateSecurityValidator.isAllowedGitHubAssetURL(checksumURL)
        else {
            state = .manualActionRequired(
                title: "Signed Checksum Asset Required",
                message: "Automatic installation is disabled because release \(release.tagName) does not include a verified SHA-256 checksum asset from GitHub Releases. Please download it manually.",
                releaseURL: release.htmlURL,
                revealAppURL: nil
            )
            return
        }

        let stagingRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("supsidian-update-\(UUID().uuidString)", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        } catch {
            state = .failed(
                title: "Staging Failed",
                message: "Could not create temporary staging directory: \(error.localizedDescription)",
                releaseURL: release.htmlURL
            )
            return
        }

        // 2. Download SHA256SUMS asset first
        state = .downloading(progress: nil, stage: "Downloading SHA-256 checksum manifest…")
        let expectedSHA256: String
        do {
            let (sumData, _) = try await downloadData(from: checksumURL)
            let sumText = String(decoding: sumData, as: UTF8.self)
            guard let parsedHash = UpdateSecurityValidator.parseSHA256Sums(
                sumText,
                expectedFilename: release.zipAssetName
            ) else {
                try? FileManager.default.removeItem(at: stagingRoot)
                state = .manualActionRequired(
                    title: "Checksum Entry Missing",
                    message: "Could not find a valid SHA-256 entry for \(release.zipAssetName) in \(release.checksumAssetName ?? "checksums"). Aborting automatic install.",
                    releaseURL: release.htmlURL,
                    revealAppURL: nil
                )
                return
            }
            expectedSHA256 = parsedHash
        } catch {
            try? FileManager.default.removeItem(at: stagingRoot)
            state = .failed(
                title: "Checksum Download Failed",
                message: error.localizedDescription,
                releaseURL: release.htmlURL
            )
            return
        }

        // 3. Download .zip asset with progress & strict redirect allowlist
        state = .downloading(progress: 0.0, stage: "Downloading \(release.zipAssetName)…")
        let downloadedZipURL = stagingRoot.appendingPathComponent(release.zipAssetName)
        do {
            let tempFile = try await downloadFile(from: release.zipDownloadURL) { [weak self] progress in
                Task { @MainActor [weak self] in
                    self?.state = .downloading(
                        progress: progress,
                        stage: "Downloading \(release.zipAssetName)…"
                    )
                }
            }
            if FileManager.default.fileExists(atPath: downloadedZipURL.path) {
                try FileManager.default.removeItem(at: downloadedZipURL)
            }
            try FileManager.default.moveItem(at: tempFile, to: downloadedZipURL)
        } catch {
            try? FileManager.default.removeItem(at: stagingRoot)
            state = .failed(
                title: "Download Failed",
                message: error.localizedDescription,
                releaseURL: release.htmlURL
            )
            return
        }

        // 4. Verify SHA-256 checksum before extracting
        state = .verifying("Verifying SHA-256 checksum…")
        do {
            let actualHash = try await Task.detached(priority: .userInitiated) {
                try Self.sha256Hex(ofFileAt: downloadedZipURL)
            }.value
            guard actualHash == expectedSHA256 else {
                try? FileManager.default.removeItem(at: stagingRoot)
                state = .manualActionRequired(
                    title: "Checksum Mismatch",
                    message: "Downloaded archive failed SHA-256 verification and was discarded.\nExpected: \(expectedSHA256)\nActual:   \(actualHash)",
                    releaseURL: release.htmlURL,
                    revealAppURL: nil
                )
                return
            }
        } catch {
            try? FileManager.default.removeItem(at: stagingRoot)
            state = .failed(
                title: "Checksum Verification Failed",
                message: error.localizedDescription,
                releaseURL: release.htmlURL
            )
            return
        }

        // 5. Unpack with ditto & inspect CFBundleIdentifier + Version
        state = .verifying("Unpacking and verifying app bundle…")
        let unpackedDir = stagingRoot.appendingPathComponent("unpacked", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: unpackedDir, withIntermediateDirectories: true)
            let unzipResult = await Self.runProcess(
                executable: "/usr/bin/ditto",
                arguments: ["-x", "-k", downloadedZipURL.path, unpackedDir.path]
            )
            guard unzipResult.exitCode == 0 else {
                try? FileManager.default.removeItem(at: stagingRoot)
                state = .failed(
                    title: "Archive Extraction Failed",
                    message: unzipResult.output.isEmpty ? "ditto exited with status \(unzipResult.exitCode)." : unzipResult.output,
                    releaseURL: release.htmlURL
                )
                return
            }
        } catch {
            try? FileManager.default.removeItem(at: stagingRoot)
            state = .failed(title: "Extraction Error", message: error.localizedDescription, releaseURL: release.htmlURL)
            return
        }

        guard let stagedAppURL = Self.findSupsidianApp(in: unpackedDir) else {
            try? FileManager.default.removeItem(at: stagingRoot)
            state = .failed(
                title: "Invalid Archive Contents",
                message: "Could not locate Supsidian.app inside \(release.zipAssetName).",
                releaseURL: release.htmlURL
            )
            return
        }

        let currentBundleID = Bundle.main.bundleIdentifier ?? "com.kulturban.supsidian"
        guard let stagedBundle = Bundle(url: stagedAppURL),
              let stagedBundleID = stagedBundle.bundleIdentifier,
              stagedBundleID == currentBundleID,
              let stagedVersionString = stagedBundle.infoDictionary?["CFBundleShortVersionString"] as? String,
              let stagedSemVer = SemanticVersion(rawValue: stagedVersionString),
              stagedSemVer == release.version
        else {
            try? FileManager.default.removeItem(at: stagingRoot)
            state = .manualActionRequired(
                title: "Bundle Verification Failed",
                message: "The downloaded application bundle did not match expected bundle identifier or version \(release.version.description).",
                releaseURL: release.htmlURL,
                revealAppURL: nil
            )
            return
        }

        // 6. Remove quarantine attribute on staged bundle only AFTER SHA-256 + Bundle ID verification passed
        _ = await Self.runProcess(
            executable: "/usr/bin/xattr",
            arguments: ["-dr", "com.apple.quarantine", stagedAppURL.path]
        )

        // 7. Check write permission at running app location
        let currentAppURL = Bundle.main.bundleURL
        let parentDirURL = currentAppURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parentDirURL.path) else {
            state = .manualActionRequired(
                title: "Permission Required to Replace App",
                message: "Supsidian does not have write permission at \(parentDirURL.path). Move the verified Supsidian.app into Applications manually and update the CLI backend.",
                releaseURL: release.htmlURL,
                revealAppURL: stagedAppURL
            )
            return
        }

        // 8. Update CLI Backend consistently BEFORE swapping app bundle
        let backendError = await updateBackendConsistently(targetVersion: release.version, tag: release.tagName)
        if let backendError {
            state = .manualActionRequired(
                title: "Backend Update Requires Attention",
                message: backendError,
                releaseURL: release.htmlURL,
                revealAppURL: stagedAppURL
            )
            return
        }

        // 9. Stage atomic swap helper script with automatic rollback
        state = .installing("Installing Supsidian \(release.version.description) and restarting…")
        do {
            try launchAtomicSwapAndRestart(
                stagedAppURL: stagedAppURL,
                currentAppURL: currentAppURL,
                stagingRoot: stagingRoot
            )
        } catch {
            state = .failed(
                title: "Install Handoff Failed",
                message: error.localizedDescription,
                releaseURL: release.htmlURL
            )
            return
        }

        NSApplication.shared.terminate(nil)
    }

    // MARK: - Backend Update Logic

    private func updateBackendConsistently(targetVersion: SemanticVersion, tag: String) async -> String? {
        let cliPath = CommandRunner.shared.cliPath
        await refreshEnvironmentStatus()

        switch backendMode {
        case .homebrew(let brewPath):
            state = .updatingBackend("Upgrading Homebrew package (supernote-obsidian-sync)…")
            let upgradeResult = await Self.runProcess(
                executable: brewPath,
                arguments: ["upgrade", "supernote-obsidian-sync"]
            )
            let updatedVerStr = await Task.detached(priority: .utility) {
                Self.queryCLIVersion(cliPath: cliPath)
            }.value
            self.installedCLIVersion = updatedVerStr

            if let updatedVerStr,
               let updatedVer = SemanticVersion(rawValue: updatedVerStr),
               updatedVer >= targetVersion {
                return nil
            }
            let reported = updatedVerStr ?? "unknown"
            let detail = upgradeResult.exitCode != 0 ? "\n\n\(upgradeResult.output)" : ""
            return "Homebrew CLI is at v\(reported), while target release is v\(targetVersion.description). Wait until the Homebrew formula is updated to \(tag) or install manually to avoid version drift.\(detail)"

        case .venvPackage(let pipPath):
            let tarballString = "\(UpdateSecurityValidator.allowedTarballPrefix)\(tag).tar.gz"
            guard let tarballURL = URL(string: tarballString),
                  UpdateSecurityValidator.isAllowedTarballURL(tarballURL)
            else {
                return "Constructed tarball URL failed security validation for tag '\(tag)'."
            }

            state = .updatingBackend("Updating Python CLI inside virtual environment…")
            let pipResult = await Self.runProcess(
                executable: pipPath.path,
                arguments: ["install", "--upgrade", tarballURL.absoluteString]
            )
            let updatedVerStr = await Task.detached(priority: .utility) {
                Self.queryCLIVersion(cliPath: cliPath)
            }.value
            self.installedCLIVersion = updatedVerStr

            guard pipResult.exitCode == 0 else {
                return "Could not update the CLI package via pip:\n\(pipResult.output)"
            }
            if let updatedVerStr,
               let updatedVer = SemanticVersion(rawValue: updatedVerStr),
               updatedVer >= targetVersion {
                return nil
            }
            return "CLI version after pip upgrade (\(updatedVerStr ?? "unknown")) did not reach v\(targetVersion.description)."

        case .editableGitCheckout(let repoDir):
            state = .updatingBackend("Checking Git checkout status…")
            let statusResult = await Self.runProcess(
                executable: "/usr/bin/git",
                arguments: ["-C", repoDir.path, "status", "--porcelain"]
            )
            if statusResult.exitCode != 0 {
                return "Could not inspect Git repository at \(repoDir.path). Verified app bundle has been revealed if needed."
            }
            if !statusResult.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "A developer Git checkout at \(repoDir.path) has uncommitted local changes. Update manually (`git pull` and rebuild or install) to avoid overwriting local work."
            }

            state = .updatingBackend("Pulling \(tag) in clean Git checkout…")
            let pullResult = await Self.runProcess(
                executable: "/usr/bin/git",
                arguments: ["-C", repoDir.path, "pull", "--ff-only"]
            )
            let updatedVerStr = await Task.detached(priority: .utility) {
                Self.queryCLIVersion(cliPath: cliPath)
            }.value
            self.installedCLIVersion = updatedVerStr

            guard pullResult.exitCode == 0 else {
                return "Git fast-forward pull failed in \(repoDir.path):\n\(pullResult.output)"
            }
            if let updatedVerStr,
               let updatedVer = SemanticVersion(rawValue: updatedVerStr),
               updatedVer >= targetVersion {
                return nil
            }
            return "Git checkout pulled, but CLI reports v\(updatedVerStr ?? "unknown") instead of v\(targetVersion.description)."

        case .unknown(let path):
            return "Could not determine how the backend CLI at '\(path)' is installed. Update the CLI manually along with the downloaded app bundle."
        }
    }

    // MARK: - Atomic App Swap Script

    private func launchAtomicSwapAndRestart(
        stagedAppURL: URL,
        currentAppURL: URL,
        stagingRoot: URL
    ) throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let backupAppURL = currentAppURL.deletingPathExtension().appendingPathExtension("app.backup-\(UUID().uuidString.prefix(8))")
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("supsidian-swap-\(UUID().uuidString).sh")

        func shellQuote(_ value: String) -> String {
            "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }

        let script = """
        #!/bin/bash
        set -u
        PID=\(pid)
        CURRENT_APP=\(shellQuote(currentAppURL.path))
        STAGED_APP=\(shellQuote(stagedAppURL.path))
        BACKUP_APP=\(shellQuote(backupAppURL.path))
        STAGING_ROOT=\(shellQuote(stagingRoot.path))

        for _ in $(seq 1 150); do
            if ! kill -0 "$PID" 2>/dev/null; then
                break
            fi
            sleep 0.1
        done

        rollback() {
            rm -rf "$CURRENT_APP"
            mv "$BACKUP_APP" "$CURRENT_APP"
            open -n "$CURRENT_APP"
            exit 1
        }

        rm -rf "$BACKUP_APP"
        if ! mv "$CURRENT_APP" "$BACKUP_APP"; then
            open -n "$CURRENT_APP"
            exit 1
        fi

        if ! mv "$STAGED_APP" "$CURRENT_APP"; then
            rollback
        fi

        if [ ! -x "$CURRENT_APP/Contents/MacOS/Supsidian" ]; then
            rollback
        fi

        if ! /usr/bin/codesign --verify --deep --strict "$CURRENT_APP" >/dev/null 2>&1; then
            rollback
        fi

        rm -rf "$BACKUP_APP" "$STAGING_ROOT"
        open -n "$CURRENT_APP"
        rm -f "$0"
        """

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [scriptURL.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    // MARK: - Download & Static Helpers

    private func downloadData(from url: URL) async throws -> (Data, URLResponse) {
        let delegate = SecureDownloadDelegate()
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.setValue("Supsidian/\(installedAppVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        return try await session.data(for: request)
    }

    private func downloadFile(
        from url: URL,
        onProgress: @escaping @Sendable (Double?) -> Void
    ) async throws -> URL {
        let delegate = SecureDownloadDelegate()
        delegate.onProgress = onProgress
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.setValue("Supsidian/\(installedAppVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 180
        let (tempURL, response) = try await session.download(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw NSError(
                domain: "SupsidianUpdater",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "GitHub returned HTTP \(http.statusCode) downloading \(url.lastPathComponent)."]
            )
        }
        return tempURL
    }

    nonisolated private static func sha256Hex(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 65_536)
            guard !chunk.isEmpty else { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func selectMacOSZipAsset(from assets: [GitHubAssetPayload]) -> GitHubAssetPayload? {
        assets.first { asset in
            let lower = asset.name.lowercased()
            return lower.hasPrefix("supsidian-") && lower.hasSuffix("-macos.zip")
        } ?? assets.first { $0.name.lowercased().hasSuffix(".zip") }
    }

    nonisolated private static func selectChecksumAsset(
        from assets: [GitHubAssetPayload],
        zipName: String
    ) -> GitHubAssetPayload? {
        let exactNames = [
            "\(zipName).sha256",
            "SHA256SUMS.txt",
            "SHA256SUMS",
            "checksums.txt"
        ]
        for target in exactNames {
            if let match = assets.first(where: { $0.name.caseInsensitiveCompare(target) == .orderedSame }) {
                return match
            }
        }
        return nil
    }

    nonisolated private static func findSupsidianApp(in directory: URL) -> URL? {
        let direct = directory.appendingPathComponent("Supsidian.app")
        if FileManager.default.fileExists(atPath: direct.path) {
            return direct
        }
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        for case let itemURL as URL in enumerator {
            if itemURL.lastPathComponent == "Supsidian.app" {
                return itemURL
            }
        }
        return nil
    }

    nonisolated private static func detectBackendInstallMode(cliPath: String) -> BackendInstallMode {
        let resolvedURL = URL(fileURLWithPath: cliPath).resolvingSymlinksInPath()
        let resolvedPath = resolvedURL.path

        if cliPath.hasPrefix("/opt/homebrew/") || resolvedPath.hasPrefix("/opt/homebrew/") {
            let brew = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/brew")
                ? "/opt/homebrew/bin/brew"
                : "/usr/local/bin/brew"
            return .homebrew(brewPath: brew)
        }
        if (cliPath.hasPrefix("/usr/local/") || resolvedPath.hasPrefix("/usr/local/"))
            && resolvedPath.contains("/Cellar/") {
            return .homebrew(brewPath: "/usr/local/bin/brew")
        }

        let cliURL = URL(fileURLWithPath: cliPath)
        let binDir = cliURL.deletingLastPathComponent()
        let venvDir = binDir.deletingLastPathComponent()
        let pipURL = binDir.appendingPathComponent("pip")
        let projectDir = venvDir.deletingLastPathComponent()
        let gitDir = projectDir.appendingPathComponent(".git")

        if FileManager.default.fileExists(atPath: gitDir.path) {
            return .editableGitCheckout(repoDir: projectDir)
        }
        if FileManager.default.isExecutableFile(atPath: pipURL.path) {
            return .venvPackage(pipPath: pipURL)
        }
        return .unknown(cliPath: cliPath)
    }

    nonisolated private static func queryCLIVersion(cliPath: String) -> String? {
        guard FileManager.default.isExecutableFile(atPath: cliPath) else {
            return nil
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: cliPath)
        process.arguments = ["--version"]
        let outPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            let raw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.isEmpty ? nil : raw
        } catch {
            return nil
        }
    }

    private static func runProcess(executable: String, arguments: [String]) async -> (exitCode: Int32, output: String) {
        await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe

            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                return (process.terminationStatus, String(decoding: data, as: UTF8.self))
            } catch {
                return (-1, error.localizedDescription)
            }
        }.value
    }
}
