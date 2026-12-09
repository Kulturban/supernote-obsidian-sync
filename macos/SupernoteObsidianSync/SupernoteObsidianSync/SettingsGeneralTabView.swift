import SwiftUI

struct SettingsGeneralTabView: View {
    @ObservedObject var model: SettingsViewModel
    @State private var showToolOverride: Bool = false

    private var toolIsValid: Bool {
        let trimmed = model.supernoteToolPath.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && FileManager.default.isExecutableFile(atPath: trimmed)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.lg) {
            SettingsGroup(
                "Default Obsidian Vault",
                footer: "Used as the default vault for relative folder paths and new folder mappings. Individual folders under Folders can also target any other Obsidian vault."
            ) {
                PathChipRow(
                    "Default Vault Location",
                    subtitle: "Default root folder of your main Obsidian vault",
                    path: model.vaultDir,
                    placeholder: "Choose your default vault folder",
                    icon: "square.stack.3d.up.fill",
                    onChoose: model.chooseVaultFolder
                )
            }

            SettingsGroup(
                "Startup",
                footer: "Supsidian stays available in the menu bar. Syncing runs on demand when you trigger it."
            ) {
                SettingsGroupRow(
                    "Open Supsidian at Login",
                    subtitle: "Launch the menu bar app automatically when signing in"
                ) {
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { model.startAtLoginEnabled },
                            set: { model.setStartAtLogin($0) }
                        )
                    )
                    .toggleStyle(.switch)
                    .labelsHidden()
                }
            }

            SettingsGroup(
                "Converter",
                footer: "supernote-tool converts .note files to PDF locally before OCR."
            ) {
                SettingsGroupRow(
                    "supernote-tool",
                    subtitle: toolIsValid
                        ? PathDisplayHelper.abbreviatedPath(model.supernoteToolPath)
                        : "Required binary not found yet"
                ) {
                    HStack(spacing: DS.Spacing.xs) {
                        StatusBadgePill(
                            title: toolIsValid ? "Connected" : "Missing",
                            systemImage: toolIsValid ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                            tint: toolIsValid ? .green : .orange
                        )

                        Button("Auto-Detect") {
                            model.autoDetectSupernoteTool()
                        }
                        .controlSize(.small)
                    }
                }

                SettingsHairline(leadingInset: 14)

                DisclosureGroup(
                    isExpanded: Binding(
                        get: { showToolOverride || !toolIsValid },
                        set: { showToolOverride = $0 }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 0) {
                        SettingsHairline(leadingInset: 14)

                        PathChipRow(
                            "Executable Path",
                            subtitle: "Override binary location manually",
                            path: model.supernoteToolPath,
                            placeholder: "/opt/homebrew/bin/supernote-tool",
                            icon: "terminal.fill",
                            onChoose: model.chooseSupernoteTool
                        )

                        SettingsHairline(leadingInset: 14)

                        SettingsGroupRow("Manual Path") {
                            HStack(spacing: DS.Spacing.xs) {
                                AutoCommitTextField(
                                    placeholder: "/opt/homebrew/bin/supernote-tool",
                                    text: $model.supernoteToolPath,
                                    monospaced: true,
                                    onCommit: model.commitAutoSave
                                )
                                .frame(maxWidth: 280)

                                Button("Install Guide…") {
                                    model.openSupernoteToolHelp()
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                } label: {
                    Text("Path Override & Setup")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                }
                .padding(.trailing, 14)
            }

            if model.statusIsError && !model.statusMessage.isEmpty {
                SettingsInlineBanner(message: model.statusMessage, tone: .error)
            }
        }
    }
}
