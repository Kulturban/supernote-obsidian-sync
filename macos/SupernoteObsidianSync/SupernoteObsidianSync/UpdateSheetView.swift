import SwiftUI
import AppKit

struct UpdateSheetView: View {
    @ObservedObject private var updater = AppUpdateManager.shared
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            headerSection
            SettingsHairline()
            contentSection
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            SettingsHairline()
            footerSection
        }
        .frame(width: 520, height: 460)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: DS.Spacing.sm) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text("Supsidian Software Update")
                    .font(.system(size: 15, weight: .semibold))

                HStack(spacing: 8) {
                    CapabilityTag(text: "App v\(updater.installedAppVersion)", systemImage: "macwindow")
                    if let cliVersion = updater.installedCLIVersion {
                        CapabilityTag(text: "CLI v\(cliVersion)", systemImage: "terminal")
                    } else {
                        CapabilityTag(text: "CLI version unknown", systemImage: "terminal")
                    }
                    if updater.hasVersionDrift {
                        StatusBadgePill(
                            title: "Version Drift",
                            systemImage: "exclamationmark.triangle.fill",
                            tint: .orange
                        )
                    }
                }
            }

            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    // MARK: - Body Content

    @ViewBuilder
    private var contentSection: some View {
        switch updater.state {
        case .idle, .checking:
            VStack(spacing: DS.Spacing.sm) {
                ProgressView()
                Text("Checking GitHub Releases for updates…")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .upToDate(let release):
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.md) {
                    SettingsInlineBanner(
                        message: "You are up to date. Supsidian \(updater.installedAppVersion) is the latest release on GitHub.",
                        tone: .success
                    )

                    if updater.hasVersionDrift {
                        SettingsInlineBanner(
                            message: "App version (v\(updater.installedAppVersion)) and CLI backend version (v\(updater.installedCLIVersion ?? "unknown")) differ. Backend mode: \(updater.backendMode.displayName).",
                            tone: .warning
                        )
                    }

                    releaseNotesCard(for: release)
                }
                .padding(18)
            }

        case .updateAvailable(let release):
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.md) {
                    SettingsGroup {
                        SettingsGroupRow(
                            "Supsidian \(release.version.description) is Available",
                            subtitle: "Currently installed: v\(updater.installedAppVersion) · Backend: \(updater.backendMode.displayName)"
                        ) {
                            if release.hasVerifiedChecksumAsset {
                                StatusBadgePill(
                                    title: "SHA-256 Verified",
                                    systemImage: "checkmark.shield.fill",
                                    tint: .green
                                )
                            } else {
                                StatusBadgePill(
                                    title: "No Checksum Asset",
                                    systemImage: "exclamationmark.shield",
                                    tint: .orange
                                )
                            }
                        }
                    }

                    if !release.hasVerifiedChecksumAsset {
                        SettingsInlineBanner(
                            message: "Automatic installation is disabled for this release because no SHA-256 checksum asset was found alongside the download archive. You can download it manually from GitHub Releases.",
                            tone: .warning
                        )
                    }

                    releaseNotesCard(for: release)
                }
                .padding(18)
            }

        case .downloading(let progress, let stage):
            progressView(title: stage, progress: progress)

        case .verifying(let stage), .updatingBackend(let stage), .installing(let stage):
            progressView(title: stage, progress: nil)

        case .manualActionRequired(let title, let message, let releaseURL, let revealAppURL):
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.md) {
                    SettingsInlineBanner(message: "\(title)\n\n\(message)", tone: .warning)

                    HStack(spacing: DS.Spacing.xs) {
                        Button("Open GitHub Releases") {
                            NSWorkspace.shared.open(releaseURL)
                        }
                        if let revealAppURL {
                            Button("Reveal Downloaded App in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([revealAppURL])
                            }
                        }
                    }
                }
                .padding(18)
            }

        case .failed(let title, let message, _):
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.md) {
                    SettingsInlineBanner(message: "\(title)\n\n\(message)", tone: .error)
                }
                .padding(18)
            }
        }
    }

    private func progressView(title: String, progress: Double?) -> some View {
        VStack(spacing: DS.Spacing.sm) {
            if let progress {
                ProgressView(value: progress, total: 1.0)
                    .progressViewStyle(.linear)
                    .frame(width: 320)
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .controlSize(.regular)
            }
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func releaseNotesCard(for release: GitHubReleaseInfo) -> some View {
        SettingsGroup("Release Notes (\(release.tagName))") {
            if release.releaseNotes.isEmpty {
                Text("No release notes provided.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(14)
            } else {
                Text(release.releaseNotes)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Footer

    private var footerSection: some View {
        HStack(spacing: DS.Spacing.xs) {
            Button("Open GitHub Releases") {
                NSWorkspace.shared.open(currentReleaseURL)
            }

            Spacer()

            switch updater.state {
            case .updateAvailable(let release):
                Button("Close") {
                    onClose()
                }
                if release.hasVerifiedChecksumAsset {
                    Button("Download & Install Update") {
                        Task {
                            await updater.downloadAndInstallUpdate(release)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }

            case .upToDate, .failed, .manualActionRequired, .idle:
                Button("Check Again") {
                    Task {
                        await updater.checkForUpdates()
                    }
                }
                Button("Close") {
                    onClose()
                }
                .keyboardShortcut(.defaultAction)

            case .checking, .downloading, .verifying, .updatingBackend, .installing:
                Button("Close") {
                    onClose()
                }
                .disabled(true)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var currentReleaseURL: URL {
        switch updater.state {
        case .upToDate(let r), .updateAvailable(let r):
            return r.htmlURL
        case .manualActionRequired(_, _, let url, _), .failed(_, _, let url):
            return url
        default:
            return UpdateSecurityValidator.releasesPageURL
        }
    }
}

@MainActor
final class UpdateWindowController: NSWindowController, NSWindowDelegate {
    static let shared = UpdateWindowController()

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 460),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Check for Updates"
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self

        let view = UpdateSheetView { [weak self] in
            self?.window?.close()
        }
        window.contentView = NSHostingView(rootView: view)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showAndCheck() {
        AppWindowLifecycleManager.shared.present(window)
        Task {
            await AppUpdateManager.shared.checkForUpdates()
        }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        AppWindowLifecycleManager.shared.windowDidMiniaturize(window)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        AppWindowLifecycleManager.shared.windowDidDeminiaturize(window)
    }

    func windowWillClose(_ notification: Notification) {
        AppWindowLifecycleManager.shared.windowWillClose(window)
    }
}
