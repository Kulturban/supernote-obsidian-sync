import SwiftUI

struct SettingsAdvancedTabView: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.section) {
            SettingsGroup(
                "Sync Safety",
                icon: "shield.lefthalf.filled",
                footer: "Syncing runs manually when triggered from the menu bar."
            ) {
                SettingsGroupRow(
                    "File Stability Wait",
                    subtitle: "Wait before reading changed files so Supernote Partner finishes writing"
                ) {
                    HStack(spacing: DS.Spacing.xs) {
                        AutoCommitTextField(
                            placeholder: "10",
                            text: $model.fileStabilityWaitSeconds,
                            monospaced: true,
                            onCommit: model.commitAutoSave
                        )
                        .frame(width: 68)

                        Text("sec")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }

                SettingsHairline(leadingInset: 14)

                SettingsGroupRow(
                    "Require Obsidian Running",
                    subtitle: "Only write synced Markdown notes while Obsidian is open"
                ) {
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { model.openRequiresObsidianRunning },
                            set: {
                                model.openRequiresObsidianRunning = $0
                                model.commitAutoSave()
                            }
                        )
                    )
                    .toggleStyle(.switch)
                    .labelsHidden()
                }
            }

            SettingsGroup(
                "Supernote Partner Automation",
                icon: "arrow.triangle.2.circlepath",
                footer: "Used only when pulling new cloud changes via Refresh or Sync All. Local syncs (Save & Sync in Edit Studio, Sync Selected, and single-file syncs) always run immediately without waiting for Supernote Partner."
            ) {
                SettingsGroupRow(
                    "Open Supernote Partner Before Sync All",
                    subtitle: "Launch Supernote Partner to fetch cloud updates before Sync All (Refresh always checks Supernote Partner)"
                ) {
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { model.openSupernotePartnerBeforeSync },
                            set: {
                                model.openSupernotePartnerBeforeSync = $0
                                model.commitAutoSave()
                            }
                        )
                    )
                    .toggleStyle(.switch)
                    .labelsHidden()
                }

                if model.openSupernotePartnerBeforeSync {
                    SettingsHairline(leadingInset: 14)

                    SettingsGroupRow("Application Name or Path") {
                        AutoCommitTextField(
                            placeholder: "Supernote Partner",
                            text: $model.supernotePartnerApp,
                            onCommit: model.commitAutoSave
                        )
                        .frame(width: 240)
                    }

                    SettingsHairline(leadingInset: 14)

                    SettingsGroupRow(
                        "Cloud Pull Delay",
                        subtitle: "Wait time for Refresh and Sync All to finish downloading cloud notes"
                    ) {
                        HStack(spacing: DS.Spacing.xs) {
                            AutoCommitTextField(
                                placeholder: "15",
                                text: $model.supernotePartnerSyncDelaySeconds,
                                monospaced: true,
                                onCommit: model.commitAutoSave
                            )
                            .frame(width: 68)

                            Text("sec")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}
