import SwiftUI

struct SettingsAdvancedTabView: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.lg) {
            SettingsGroup(
                "Sync Safety",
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
                footer: "Opens Supernote Partner automatically before running a sync so cloud notes download first."
            ) {
                SettingsGroupRow(
                    "Open Supernote Partner Before Sync",
                    subtitle: "Launch Supernote Partner and wait briefly before processing"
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

                    SettingsGroupRow("Sync Delay") {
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
