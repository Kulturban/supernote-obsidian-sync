import SwiftUI

struct SettingsGeneralTabView: View {
    @ObservedObject var model: SettingsViewModel
    @State private var showToolOverride: Bool = false

    private var toolIsValid: Bool {
        let trimmed = model.supernoteToolPath.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && FileManager.default.isExecutableFile(atPath: trimmed)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.section) {
            SettingsGroup(
                "Default Obsidian Vault",
                icon: "square.stack.3d.up",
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
                icon: "power",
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
                icon: "wrench.and.screwdriver",
                footer: "Supernote stores notes in a proprietary .note format that Obsidian and OCR models cannot read directly. supernote-tool runs locally on your Mac to convert .note files into PDFs and page images for OCR, Sync Edit Studio previews, and embedded PDFs in Obsidian."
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

                        if !toolIsValid {
                            Button("Install Guide…") {
                                model.openSupernoteToolHelp()
                            }
                            .controlSize(.small)
                        }
                    }
                }

                SettingsHairline(leadingInset: 14)

                SettingsDisclosureSection(
                    "Custom Path Override",
                    isExpanded: Binding(
                        get: { showToolOverride || !toolIsValid },
                        set: { showToolOverride = $0 }
                    )
                ) {
                    PathChipRow(
                        "Executable Path",
                        subtitle: "Select a custom supernote-tool binary",
                        path: model.supernoteToolPath,
                        placeholder: "/opt/homebrew/bin/supernote-tool",
                        icon: "terminal.fill",
                        onChoose: model.chooseSupernoteTool
                    )

                    if toolIsValid {
                        SettingsHairline(leadingInset: 14)

                        HStack {
                            Spacer()
                            Button("Install Guide…") {
                                model.openSupernoteToolHelp()
                            }
                            .buttonStyle(.borderless)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }
                }
            }

            if model.statusIsError && !model.statusMessage.isEmpty {
                SettingsInlineBanner(message: model.statusMessage, tone: .error)
            }
        }
    }
}
