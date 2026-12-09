import SwiftUI
import AppKit

struct SettingsAboutTabView: View {
    @ObservedObject var model: SettingsViewModel
    @ObservedObject private var updater = AppUpdateManager.shared

    private var appVersionString: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"
        return "Version \(version) (Build \(build))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.section) {
            SettingsGroup {
                HStack(spacing: DS.Spacing.md) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Supsidian")
                            .font(.system(size: 16, weight: .semibold))

                        HStack(spacing: 6) {
                            Text(appVersionString)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)

                            if let cliVersion = updater.installedCLIVersion {
                                Text("· CLI v\(cliVersion)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(updater.hasVersionDrift ? .orange : .secondary)
                            }
                        }

                        Text("Supernote → Obsidian Sync for macOS")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button {
                        UpdateWindowController.shared.showAndCheck()
                    } label: {
                        Label("Check for Updates…", systemImage: "arrow.down.circle")
                    }
                    .controlSize(.regular)
                }
                .padding(16)
            }

            SettingsGroup(
                "Diagnostics & Files",
                icon: "stethoscope",
                footer: "Diagnostics verify Python dependencies, OCR configuration, and folder access."
            ) {
                SettingsGroupRow(
                    "Setup Assistant",
                    subtitle: "Walk through converter, Obsidian vault, folder, and OCR setup"
                ) {
                    Button {
                        OnboardingWizardWindowController.shared.show()
                    } label: {
                        Label("Run Setup Assistant…", systemImage: "wand.and.stars")
                    }
                    .controlSize(.regular)
                }

                SettingsHairline(leadingInset: 14)

                SettingsGroupRow(
                    "System Diagnostics",
                    subtitle: "Check vault, converter, OCR provider, and synced folders"
                ) {
                    Button {
                        if model.savedSettingsExist {
                            CommandRunner.shared.runAndShow(["--diagnose"], title: "Diagnostics")
                        } else {
                            model.statusIsError = true
                            model.statusMessage = "Complete and save required settings first to run diagnostics."
                        }
                    } label: {
                        Label("Run Diagnostics", systemImage: "stethoscope")
                    }
                    .controlSize(.regular)
                }

                SettingsHairline(leadingInset: 14)

                SettingsGroupRow(
                    "Configuration Directory",
                    subtitle: "~/Library/Application Support/Supernote Obsidian Sync"
                ) {
                    Button {
                        CommandRunner.shared.runSilently(["--open-settings"], title: "Open Settings")
                    } label: {
                        Label("Open Settings Folder", systemImage: "folder")
                    }
                    .controlSize(.regular)
                }

                SettingsHairline(leadingInset: 14)

                SettingsGroupRow(
                    "Sync Log",
                    subtitle: "Inspect recent sync runs and OCR timings"
                ) {
                    Button {
                        CommandRunner.shared.runSilently(["--open-log"], title: "Open Log")
                    } label: {
                        Label("Open Log File", systemImage: "doc.text")
                    }
                    .controlSize(.regular)
                }
            }

            if !model.savedSettingsExist && model.statusIsError && !model.statusMessage.isEmpty {
                SettingsInlineBanner(message: model.statusMessage, tone: .warning)
            }
        }
    }
}
