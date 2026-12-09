import SwiftUI

struct SettingsSetupView: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.lg) {
            SettingsGroup(
                model.setupReady ? "Setup Complete" : "Getting Started",
                footer: model.setupReady
                    ? "All required settings are configured. You can now sync your notebooks from the menu bar."
                    : "Complete each step below. Changes are saved automatically as you configure them."
            ) {
                VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                    HStack(spacing: DS.Spacing.xs) {
                        ForEach(SetupStep.allCases) { step in
                            let complete = model.isSetupStepComplete(step)
                            let current = model.nextSetupStep == step
                            Circle()
                                .fill(
                                    complete
                                        ? Color.green
                                        : (current ? Color.accentColor : Color.secondary.opacity(0.25))
                                )
                                .frame(width: current ? 10 : 8, height: current ? 10 : 8)
                        }

                        Spacer()

                        Text("\(model.completedSetupCount) of \(SetupStep.allCases.count) complete")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }

                    if let step = model.nextSetupStep {
                        HStack(spacing: DS.Spacing.sm) {
                            SidebarIconBadge(systemName: step.icon, color: .accentColor, isSelected: true)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Step \(step.number): \(step.title)")
                                    .font(.system(size: 14, weight: .semibold))
                                Text(step.description)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    } else {
                        HStack(spacing: DS.Spacing.sm) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(.green)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Ready to Sync")
                                    .font(.system(size: 14, weight: .semibold))
                                Text("All required steps are configured.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            Button("Run Diagnostics") {
                                CommandRunner.shared.runAndShow(["--diagnose"], title: "Diagnostics")
                            }
                            .disabled(!model.savedSettingsExist)
                        }
                    }
                }
                .padding(14)
            }

            if let step = model.nextSetupStep {
                stepContent(step)
            }
        }
    }

    @ViewBuilder
    private func stepContent(_ step: SetupStep) -> some View {
        switch step {
        case .obsidianVault:
            SettingsGroup(
                "Choose Your Default Obsidian Vault",
                footer: "Used as the default vault for relative folder paths and new mappings. Individual folders can still point to other vaults."
            ) {
                PathChipRow(
                    "Default Vault Location",
                    subtitle: "Select the root folder of your main Obsidian vault",
                    path: model.vaultDir,
                    placeholder: "Select default vault folder",
                    icon: "square.stack.3d.up.fill",
                    onChoose: model.chooseVaultFolder
                )
            }

        case .supernoteTool:
            SettingsGroup(
                "Connect supernote-tool",
                footer: "supernote-tool converts .note files into PDFs locally before OCR."
            ) {
                PathChipRow(
                    "supernote-tool",
                    subtitle: "Executable converter binary",
                    path: model.supernoteToolPath,
                    placeholder: "/opt/homebrew/bin/supernote-tool",
                    icon: "terminal.fill",
                    onChoose: model.chooseSupernoteTool
                )

                SettingsHairline(leadingInset: 14)

                SettingsGroupRow("Quick Setup") {
                    HStack(spacing: DS.Spacing.xs) {
                        Button("Auto-Detect") {
                            model.autoDetectSupernoteTool()
                        }

                        Button("Install Guide…") {
                            model.openSupernoteToolHelp()
                        }
                    }
                }
            }

        case .ocrProvider:
            OCRProviderConfigurationView(model: model)

        case .folders:
            VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                FolderMappingsEditorView(
                    model: model,
                    emptyMessage: "Add at least one Supernote folder to finish setup."
                )

                SettingsGroup("Suggested Supernote Partner Path") {
                    SettingsGroupRow(
                        "Detected Location",
                        subtitle: PathDisplayHelper.abbreviatedPath(model.suggestedSupernoteFolderPath)
                    ) {
                        if PathDisplayHelper.canReveal(model.suggestedSupernoteFolderPath) {
                            Button {
                                PathDisplayHelper.revealInFinder(model.suggestedSupernoteFolderPath)
                            } label: {
                                Image(systemName: "arrow.up.forward.square")
                                    .font(.system(size: 13))
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                            .help("Reveal in Finder")
                        }
                    }
                }
            }
        }
    }
}
