import SwiftUI

struct SettingsFoldersTabView: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.section) {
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
            SettingsGroup("Synced Folders", icon: "folder") {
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
                SettingsGroup(
                    "Synced Folders",
                    icon: "folder",
                    footer: "Notes and attachments can target subfolders inside your Default Vault or any folder in another Obsidian vault.",
                    headerTrailing: {
                        Button {
                            model.addNotebook()
                        } label: {
                            Label("New Folder", systemImage: "plus")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Add a synced Supernote folder")
                    }
                ) {
                    folderTabBar
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.primary.opacity(0.025))

                    SettingsHairline()

                    if let activeNotebook = model.selectedNotebook {
                        let activeID = activeNotebook.id

                        VStack(alignment: .leading, spacing: 0) {
                            SettingsGroupRow(
                                activeNotebook.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? "Unnamed Folder"
                                    : activeNotebook.name,
                                subtitle: "Supernote source mapped to Obsidian folders"
                            ) {
                                Button(role: .destructive) {
                                    NSApp.keyWindow?.makeFirstResponder(nil)
                                    if let current = model.notebooks.first(where: { $0.id == activeID }) {
                                        model.removeNotebook(current)
                                    }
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
                                    text: Binding(
                                        get: {
                                            SafeCollectionHelper.value(
                                                for: activeID,
                                                in: model.notebooks,
                                                keyPath: \.name,
                                                default: ""
                                            )
                                        },
                                        set: { newValue in
                                            _ = SafeCollectionHelper.setValue(
                                                newValue,
                                                for: activeID,
                                                in: &model.notebooks,
                                                keyPath: \.name
                                            )
                                        }
                                    ),
                                    onCommit: model.commitAutoSave
                                )
                                .frame(width: 260)
                            }

                            SettingsHairline(leadingInset: 14)

                            PathChipRow(
                                "Supernote Folder",
                                subtitle: "Local folder synced by Supernote Partner",
                                path: activeNotebook.source_dir,
                                placeholder: "Select Supernote folder",
                                icon: "folder.fill",
                                onChoose: {
                                    if let current = model.notebooks.first(where: { $0.id == activeID }) {
                                        model.chooseSupernoteFolder(for: current)
                                    }
                                }
                            )

                            SettingsHairline(leadingInset: 14)

                            vaultAwareFolderRow(
                                title: "Obsidian Notes Folder",
                                subtitle: notesFolderSubtitle(for: activeNotebook),
                                text: Binding(
                                    get: {
                                        SafeCollectionHelper.value(
                                            for: activeID,
                                            in: model.notebooks,
                                            keyPath: \.obsidian_note_folder,
                                            default: ""
                                        )
                                    },
                                    set: { newValue in
                                        _ = SafeCollectionHelper.setValue(
                                            newValue,
                                            for: activeID,
                                            in: &model.notebooks,
                                            keyPath: \.obsidian_note_folder
                                        )
                                    }
                                ),
                                placeholder: "Supernote",
                                effectiveBaseVault: effectiveVaultRoot(for: activeNotebook).path,
                                onChoose: {
                                    if let current = model.notebooks.first(where: { $0.id == activeID }) {
                                        model.chooseObsidianFolder(for: current)
                                    }
                                }
                            )

                            SettingsHairline(leadingInset: 14)

                            vaultAwareFolderRow(
                                title: "Attachments Folder",
                                subtitle: "Relative to this folder's vault (or full path)",
                                text: Binding(
                                    get: {
                                        SafeCollectionHelper.value(
                                            for: activeID,
                                            in: model.notebooks,
                                            keyPath: \.attachment_folder,
                                            default: ""
                                        )
                                    },
                                    set: { newValue in
                                        _ = SafeCollectionHelper.setValue(
                                            newValue,
                                            for: activeID,
                                            in: &model.notebooks,
                                            keyPath: \.attachment_folder
                                        )
                                    }
                                ),
                                placeholder: "Attachments/Supernote",
                                effectiveBaseVault: effectiveVaultRoot(for: activeNotebook).path,
                                onChoose: {
                                    if let current = model.notebooks.first(where: { $0.id == activeID }) {
                                        model.chooseAttachmentFolder(for: current)
                                    }
                                }
                            )

                            SettingsHairline(leadingInset: 14)

                            SettingsDisclosureSection("Advanced Folder Options", isExpanded: $showAdvancedFolderOptions) {
                                SettingsGroupRow(
                                    "State File",
                                    subtitle: "Tracks synced note signatures in Application Support"
                                ) {
                                    AutoCommitTextField(
                                        placeholder: "processed_notes.json",
                                        text: Binding(
                                            get: {
                                                SafeCollectionHelper.value(
                                                    for: activeID,
                                                    in: model.notebooks,
                                                    keyPath: \.state_file,
                                                    default: ""
                                                )
                                            },
                                            set: { newValue in
                                                _ = SafeCollectionHelper.setValue(
                                                    newValue,
                                                    for: activeID,
                                                    in: &model.notebooks,
                                                    keyPath: \.state_file
                                                )
                                            }
                                        ),
                                        monospaced: true,
                                        onCommit: model.commitAutoSave
                                    )
                                    .frame(width: 260)
                                }
                            }
                        }
                        .id(activeID)
                    }
                }

                if let activeNotebook = model.selectedNotebook {
                    let overlappingChildren = FolderOverlapResolver.overlappingChildNames(
                        forSourceDir: activeNotebook.source_dir,
                        others: model.notebooks
                            .filter { $0.id != activeNotebook.id }
                            .map { ($0.name.isEmpty ? "Unnamed Folder" : $0.name, $0.source_dir) }
                    )
                    if !overlappingChildren.isEmpty {
                        SettingsInlineBanner(
                            message: "Subfolders with their own mapping (\(overlappingChildren.joined(separator: ", "))) are automatically excluded from this folder so notes are never synced twice.",
                            tone: .info
                        )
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
            }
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

        return HStack(alignment: .center, spacing: DS.Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)

                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minWidth: 140, maxWidth: 220, alignment: .leading)

            Spacer(minLength: DS.Spacing.xs)

            HStack(spacing: DS.Spacing.xs) {
                AutoCommitTextField(
                    placeholder: placeholder,
                    text: text,
                    onCommit: model.commitAutoSave
                )
                .frame(minWidth: 160, maxWidth: 260)

                if (isAbsolute || !resolvedBase.isEmpty)
                    && PathDisplayHelper.canReveal(text.wrappedValue, relativeTo: revealBase) {
                    Button {
                        PathDisplayHelper.revealInFinder(text.wrappedValue, relativeTo: revealBase)
                    } label: {
                        Image(systemName: "arrow.up.forward.square")
                            .font(.system(size: 13))
                    }
                    .frame(width: 20, height: 20)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .layoutPriority(2)
                    .help("Reveal in Finder")
                }

                Button("Choose…", action: onChoose)
                    .controlSize(.regular)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(2)
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 40)
    }
}
