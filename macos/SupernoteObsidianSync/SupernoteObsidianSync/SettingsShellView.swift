import SwiftUI
import AppKit

struct SettingsShellView: View {
    @ObservedObject var model: SettingsViewModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var showSetupPopover = false

    private var visibleSections: [SettingsSection] {
        SettingsSection.allCases.filter { $0 != .setup }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            SettingsHairline()
                .frame(width: DS.hairline)
                .frame(maxHeight: .infinity)
            detailPane
        }
        .frame(minWidth: 820, minHeight: 560)
        .onChange(of: model.setupReady) { _, ready in
            if ready && model.selectedSection == .setup {
                model.selectedSection = .obsidianSettings
            }
        }
    }

    // MARK: - Translucent Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            // Reserve breathing room below macOS window traffic lights
            Spacer()
                .frame(height: 30)

            VStack(spacing: 3) {
                ForEach(visibleSections) { section in
                    sidebarRow(section)
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            sidebarStatusFooter
                .padding(.horizontal, 10)
                .padding(.bottom, DS.Spacing.sm)
        }
        .frame(width: 216)
        .frame(maxHeight: .infinity)
        .background(
            VisualEffectBackground(
                material: .sidebar,
                blendingMode: .behindWindow
            )
            .ignoresSafeArea()
        )
    }

    private func sidebarRow(_ section: SettingsSection) -> some View {
        let isSelected = model.selectedSection == section

        return Button {
            NSApp.keyWindow?.makeFirstResponder(nil)
            model.selectedSection = section
        } label: {
            HStack(spacing: 10) {
                SidebarIconBadge(
                    systemName: section.icon,
                    color: section.badgeColor,
                    isSelected: isSelected
                )

                Text(section.displayTitle)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .fill(isSelected ? Color.primary.opacity(0.09) : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }

    private var sidebarStatusFooter: some View {
        Button {
            showSetupPopover.toggle()
        } label: {
            HStack(spacing: DS.Spacing.xs) {
                Circle()
                    .fill(model.setupReady ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)

                VStack(alignment: .leading, spacing: 1) {
                    Text(model.setupReady ? "Ready to sync" : "Setup incomplete")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)

                    Text("\(model.completedSetupCount)/\(SetupStep.allCases.count) checks passed")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: DS.hairline)
            )
        }
        .buttonStyle(.plain)
        .help("Inspect setup checklist")
        .popover(isPresented: $showSetupPopover, arrowEdge: .trailing) {
            setupChecklistPopover
        }
    }

    private var setupChecklistPopover: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            HStack(spacing: DS.Spacing.xs) {
                Image(systemName: model.setupReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(model.setupReady ? .green : .orange)

                Text(model.setupReady ? "Configuration Complete" : "Setup Checklist")
                    .font(.system(size: 13, weight: .semibold))

                Spacer()
            }

            SettingsHairline()

            VStack(spacing: 6) {
                ForEach(Array(model.setupItems.enumerated()), id: \.offset) { _, item in
                    let (title, isComplete, detail, targetSection) = item
                    Button {
                        showSetupPopover = false
                        model.selectedSection = targetSection
                    } label: {
                        HStack(spacing: DS.Spacing.xs) {
                            Image(systemName: isComplete ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                .font(.system(size: 12.5))
                                .foregroundStyle(isComplete ? .green : .orange)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(title)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.primary)

                                Text(PathDisplayHelper.abbreviatedPath(detail))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer()

                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            SettingsHairline()

            HStack {
                Button("Run Setup Assistant…") {
                    showSetupPopover = false
                    OnboardingWizardWindowController.shared.show()
                }
                .controlSize(.small)

                Button("Diagnostics") {
                    showSetupPopover = false
                    if model.savedSettingsExist {
                        CommandRunner.shared.runAndShow(["--diagnose"], title: "Diagnostics")
                    } else {
                        model.selectedSection = .diagnostics
                    }
                }
                .controlSize(.small)
                .disabled(!model.savedSettingsExist)

                Spacer()

                Button("Close") {
                    showSetupPopover = false
                }
                .controlSize(.small)
            }
        }
        .padding(DS.Spacing.md)
        .frame(width: 310)
    }

    // MARK: - Detail Pane

    private var detailPane: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                detailHeader
                SettingsHairline()

                ScrollView {
                    VStack(alignment: .leading, spacing: DS.Spacing.section) {
                        activeTabContent
                    }
                    .frame(maxWidth: 680, alignment: .leading)
                    .padding(.horizontal, DS.Spacing.xl)
                    .padding(.top, DS.Spacing.lg)
                    .padding(.bottom, model.hasUnsavedChanges ? 76 : DS.Spacing.xl)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .background(DS.Surface.settingsCanvas(colorScheme))

            if model.hasUnsavedChanges {
                floatingUnsavedBar
                    .padding(.horizontal, DS.Spacing.lg)
                    .padding(.bottom, DS.Spacing.md)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.18), value: model.hasUnsavedChanges)
        .animation(.easeInOut(duration: 0.18), value: model.saveFeedbackVisible)
    }

    private var detailHeader: some View {
        HStack(alignment: .center, spacing: DS.Spacing.sm) {
            Text(model.selectedSection.displayTitle)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.primary)

            Spacer()

            if model.saveFeedbackVisible {
                StatusBadgePill(
                    title: "Saved",
                    systemImage: "checkmark.circle.fill",
                    tint: .green
                )
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
        }
        .padding(.horizontal, DS.Spacing.xl)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background(DS.Surface.settingsCanvas(colorScheme))
    }

    @ViewBuilder
    private var activeTabContent: some View {
        switch model.selectedSection {
        case .setup:
            SettingsGeneralTabView(model: model)
        case .obsidianSettings:
            SettingsGeneralTabView(model: model)
        case .folders:
            SettingsFoldersTabView(model: model)
        case .ocrTasks:
            SettingsOCRTabView(model: model)
        case .advanced:
            SettingsAdvancedTabView(model: model)
        case .diagnostics:
            SettingsAboutTabView(model: model)
        }
    }

    private var floatingUnsavedBar: some View {
        let errors = model.validateSettings()
        let firstError = errors.first

        return HStack(spacing: DS.Spacing.sm) {
            if let firstError {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.orange)

                Text(firstError)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(errors.joined(separator: "\n"))
            } else {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 7, height: 7)

                Text("Unsaved changes")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
            }

            Spacer(minLength: DS.Spacing.sm)

            Button("Revert") {
                model.revertUnsavedChanges()
            }
            .controlSize(.small)

            if errors.isEmpty || !model.setupReady {
                Button("Save") {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    model.save(showFeedback: true)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut("s", modifiers: .command)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 640)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.xl, style: .continuous)
                .fill(.regularMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.xl, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.7), lineWidth: DS.hairline)
        )
        .shadow(color: Color.black.opacity(0.12), radius: 12, y: 4)
    }
}
