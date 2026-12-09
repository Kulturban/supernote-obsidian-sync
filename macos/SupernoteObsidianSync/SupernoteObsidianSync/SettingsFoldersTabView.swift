import SwiftUI

struct SettingsFoldersTabView: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            FolderMappingsEditorView(
                model: model,
                emptyMessage: "Add a Supernote folder to start syncing it to Obsidian."
            )
        }
    }
}

struct FolderMappingsEditorView: View {
    @ObservedObject var model: SettingsViewModel
    let emptyMessage: String
    @State private var showAdvancedFolderOptions = false

    var body: some View {
        if model.notebooks.isEmpty {
            SettingsGroup("Synced Folders") {
                VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                    HStack(spacing: DS.Spacing.sm) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 22))
                            .foregroundStyle(.secondary)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("No Folders Configured")
                                .font(.system(size: 13, weight: .semibold))
                            Text(emptyMessage)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button("Add Folder…") {
                            model.addNotebook()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(14)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                folderTabBar

                if let activeNotebook = model.selectedNotebook,
                   let index = model.notebooks.firstIndex(where: { $0.id == activeNotebook.id }) {
                    SettingsGroup(
                        nil,
                        footer: "Notes and attachments can target subfolders inside your Default Vault or any folder in another Obsidian vault."
                    ) {
                        SettingsGroupRow(
                            model.notebooks[index].name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? "Unnamed Folder"
                                : model.notebooks[index].name,
                            subtitle: "Supernote source mapped to Obsidian folders"
                        ) {
                            Button(role: .destructive) {
                                model.removeNotebook(activeNotebook)
                            } label: {
                                Label("Remove", systemImage: "trash")
                                    .font(.system(size: 12))
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.red)
                        }

                        SettingsHairline(leadingInset: 14)

                        SettingsGroupRow("Display Name") {
                            AutoCommitTextField(
                                placeholder: "Folder name",
                                text: $model.notebooks[index].name,
                                onCommit: model.commitAutoSave
                            )
                            .frame(width: 260)
                        }

                        SettingsHairline(leadingInset: 14)

                        PathChipRow(
                            "Supernote Folder",
                            subtitle: "Local folder synced by Supernote Partner",
                            path: model.notebooks[index].source_dir,
                            placeholder: "Select Supernote folder",
                            icon: "folder.fill",
                            onChoose: { model.chooseSupernoteFolder(for: activeNotebook) }
                        )

                        SettingsHairline(leadingInset: 14)

                        vaultAwareFolderRow(
                            title: "Obsidian Notes Folder",
                            subtitle: notesFolderSubtitle(for: model.notebooks[index]),
                            text: $model.notebooks[index].obsidian_note_folder,
                            placeholder: "Supernote",
                            effectiveBaseVault: effectiveVaultRoot(for: model.notebooks[index]).path,
                            onChoose: { model.chooseObsidianFolder(for: activeNotebook) }
                        )

                        SettingsHairline(leadingInset: 14)

                        vaultAwareFolderRow(
                            title: "Attachments Folder",
                            subtitle: "Relative to this folder's vault (or full path)",
                            text: $model.notebooks[index].attachment_folder,
                            placeholder: "Attachments/Supernote",
                            effectiveBaseVault: effectiveVaultRoot(for: model.notebooks[index]).path,
                            onChoose: { model.chooseAttachmentFolder(for: activeNotebook) }
                        )

                        SettingsHairline(leadingInset: 14)

                        DisclosureGroup(isExpanded: $showAdvancedFolderOptions) {
                            VStack(spacing: 0) {
                                SettingsHairline(leadingInset: 14)

                                SettingsGroupRow(
                                    "State File",
                                    subtitle: "Tracks synced note signatures in Application Support"
                                ) {
                                    AutoCommitTextField(
                                        placeholder: "processed_notes.json",
                                        text: $model.notebooks[index].state_file,
                                        monospaced: true,
                                        onCommit: model.commitAutoSave
                                    )
                                    .frame(width: 260)
                                }
                            }
                        } label: {
                            Text("Advanced Folder Options")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                        }
                        .padding(.trailing, 14)
                    }
                }
            }
        }
    }

    private var folderTabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.notebooks) { notebook in
                    let isSelected = model.selectedNotebook?.id == notebook.id
                    let tabTitle = notebook.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "Unnamed Folder"
                        : notebook.name

                    Button {
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        model.selectedNotebookID = notebook.id
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isSelected ? "folder.fill" : "folder")
                                .font(.system(size: 11.5, weight: .medium))
                            Text(tabTitle)
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                        .background(
                            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.05))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                .strokeBorder(
                                    isSelected ? Color.accentColor.opacity(0.45) : Color(nsColor: .separatorColor).opacity(0.4),
                                    lineWidth: DS.hairline
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    model.addNotebook()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                        Text("New Folder")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .foregroundStyle(.secondary)
                    .background(
                        RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                            .strokeBorder(
                                Color(nsColor: .separatorColor).opacity(0.7),
                                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                            )
                    )
                }
                .buttonStyle(.plain)
                .help("Add a synced Supernote folder")
            }
            .padding(.vertical, 2)
        }
    }

    private func effectiveVaultRoot(for notebook: NotebookConfig) -> URL {
        if let targetURL = VaultPathResolver.resolveTargetDirectory(
            folder: notebook.obsidian_note_folder,
            defaultVaultDir: model.vaultDir
        ) {
            return VaultPathResolver.findVaultRoot(for: targetURL, fallbackVaultDir: model.vaultDir)
        }
        return VaultPathResolver.expandedStandardizedURL(for: model.vaultDir)
            ?? FileManager.default.homeDirectoryForCurrentUser
    }

    private func notesFolderSubtitle(for notebook: NotebookConfig) -> String {
        let raw = notebook.obsidian_note_folder.trimmingCharacters(in: .whitespacesAndNewlines)
        if VaultPathResolver.isExplicitAbsoluteOrTilde(raw),
           let targetURL = VaultPathResolver.resolveTargetDirectory(folder: raw, defaultVaultDir: model.vaultDir),
           let detectedVaultName = VaultPathResolver.detectVaultName(for: targetURL) {
            return "External Obsidian vault detected: \(detectedVaultName)"
        }
        if VaultPathResolver.isExplicitAbsoluteOrTilde(raw) {
            return "Absolute destination path (outside Default Vault)"
        }
        return "Subfolder in Default Vault or full path to another vault"
    }

    private func vaultAwareFolderRow(
        title: String,
        subtitle: String,
        text: Binding<String>,
        placeholder: String,
        effectiveBaseVault: String,
        onChoose: @escaping () -> Void
    ) -> some View {
        let baseVault = model.vaultDir.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedBase = effectiveBaseVault.isEmpty ? baseVault : effectiveBaseVault
        let isAbsolute = VaultPathResolver.isExplicitAbsoluteOrTilde(text.wrappedValue)
        let revealBase: String? = isAbsolute ? nil : (resolvedBase.isEmpty ? nil : resolvedBase)

        return SettingsGroupRow(title, subtitle: subtitle) {
            HStack(spacing: DS.Spacing.xs) {
                AutoCommitTextField(
                    placeholder: placeholder,
                    text: text,
                    onCommit: model.commitAutoSave
                )
                .frame(width: 220)

                if (isAbsolute || !resolvedBase.isEmpty)
                    && PathDisplayHelper.canReveal(text.wrappedValue, relativeTo: revealBase) {
                    Button {
                        PathDisplayHelper.revealInFinder(text.wrappedValue, relativeTo: revealBase)
                    } label: {
                        Image(systemName: "arrow.up.forward.square")
                            .font(.system(size: 13))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Reveal in Finder")
                }

                Button("Choose…", action: onChoose)
                    .controlSize(.regular)
            }
        }
    }
}
