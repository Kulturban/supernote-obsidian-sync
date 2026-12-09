import SwiftUI
import AppKit

struct LocalModelAdvisorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: SettingsViewModel

    @State private var hardware = MacHardwareProfile.current()
    @State private var queryResult: OllamaModelQueryResult? = nil
    @State private var isCheckingOllama = true

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            SettingsHairline()

            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.md) {
                    hardwareSummaryCard

                    if !hardware.isAppleSilicon {
                        SettingsInlineBanner(
                            message: "Intel Macs run local vision-language models significantly slower than Apple Silicon. Consider a Cloud VLM provider if page latency is too high.",
                            tone: .info
                        )
                    }

                    if hardware.recommendedTier == .ram8GB {
                        SettingsInlineBanner(
                            message: "On 8 GB Macs, running 'Local Ollama + Marker (Auto Layout · Experimental)' sequentially can cause heavy memory swapping. 'Local Ollama (Manual Layout)' with Sync Edit Studio or a Cloud VLM is more stable.",
                            tone: .warning
                        )
                    }

                    ForEach(LocalModelCatalog.orderedTiers(prioritizing: hardware.recommendedTier)) { tier in
                        tierSection(for: tier)
                    }
                }
                .padding(DS.Spacing.lg)
            }

            SettingsHairline()

            HStack {
                if case .ollamaNotInstalled = queryResult {
                    Button("Download Ollama…") {
                        model.openOllamaDownloadPage()
                    }
                    .controlSize(.regular)
                }

                Spacer()

                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .controlSize(.regular)
            }
            .padding(.horizontal, DS.Spacing.lg)
            .padding(.vertical, 12)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: 600, height: 590)
        .background(Color(nsColor: .windowBackgroundColor))
        .task {
            await refreshOllamaStatus()
        }
    }

    // MARK: - Header & Hardware Summary

    private var headerBar: some View {
        HStack(spacing: DS.Spacing.xs) {
            Image(systemName: "cpu")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor)

            VStack(alignment: .leading, spacing: 1) {
                Text("Which Local Model Fits My Mac?")
                    .font(.system(size: 14, weight: .semibold))
                Text("Verified native-vision Ollama models matched to your Mac's memory")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                Task { await refreshOllamaStatus() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isCheckingOllama)
            .help("Refresh installed Ollama models")
        }
        .padding(.horizontal, DS.Spacing.lg)
        .padding(.vertical, 14)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var hardwareSummaryCard: some View {
        SettingsGroup {
            HStack(spacing: DS.Spacing.sm) {
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 38, height: 38)
                    .overlay(
                        Image(systemName: "desktopcomputer")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(hardware.architectureLabel)
                        .font(.system(size: 13, weight: .semibold))
                    Text("\(hardware.memoryLabel) · Best match: \(hardware.recommendedTier.title)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                ollamaStatusPill
            }
            .padding(14)
        }
    }

    @ViewBuilder
    private var ollamaStatusPill: some View {
        if isCheckingOllama {
            HStack(spacing: 5) {
                ProgressView()
                    .controlSize(.mini)
                Text("Checking Ollama…")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
        } else {
            switch queryResult {
            case .available(let models):
                StatusBadgePill(
                    title: "Ollama Ready (\(models.count))",
                    systemImage: "checkmark.circle.fill",
                    tint: .green
                )
            case .ollamaNotRunning:
                StatusBadgePill(
                    title: "Ollama Not Running",
                    systemImage: "moon.zzz",
                    tint: .orange
                )
            case .ollamaNotInstalled:
                StatusBadgePill(
                    title: "Ollama Not Found",
                    systemImage: "exclamationmark.triangle",
                    tint: .orange
                )
            case .none:
                EmptyView()
            }
        }
    }

    // MARK: - RAM Tier Cards

    private func tierSection(for tier: MacMemoryTier) -> some View {
        let isMatched = tier == hardware.recommendedTier
        let items = LocalModelCatalog.recommendations(for: tier)

        return VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            HStack(spacing: 8) {
                Text(tier.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                if isMatched {
                    StatusBadgePill(
                        title: "Recommended for your Mac",
                        systemImage: "sparkles",
                        tint: .accentColor
                    )
                }

                Spacer()
            }
            .padding(.horizontal, DS.Spacing.xxs)

            SettingsGroup(nil, footer: tier.summary) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        SettingsHairline(leadingInset: 14)
                    }
                    modelRecommendationRow(item, tierMatchesMac: isMatched)
                }
            }
        }
    }

    private func modelRecommendationRow(
        _ item: LocalOllamaModelRecommendation,
        tierMatchesMac: Bool
    ) -> some View {
        let installedSet: Set<String> = {
            if case .available(let models) = queryResult { return models }
            return []
        }()
        let isInstalled = LocalModelCatalog.isModelInstalled(item.tag, installedModels: installedSet)
        let isCurrentModel = model.localOllamaModelName.caseInsensitiveCompare(item.tag) == .orderedSame
        let canPullFromAdvisor: Bool = {
            if case .available = queryResult { return !isInstalled }
            return false
        }()

        return HStack(alignment: .center, spacing: DS.Spacing.sm) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.tag)
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)

                    if item.isTopPickForTier && tierMatchesMac {
                        StatusBadgePill(title: "Top Pick", systemImage: "star.fill", tint: .accentColor)
                    } else if item.isTopPickForTier {
                        CapabilityTag(text: "Top Pick", systemImage: "star")
                    }

                    if isInstalled {
                        StatusBadgePill(title: "Installed", systemImage: "checkmark.circle.fill", tint: .green)
                    }
                }

                Text(item.bestFor)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    CapabilityTag(text: item.approxDownloadSize, systemImage: "internaldrive")
                    CapabilityTag(text: item.speedProfile, systemImage: "gauge.medium")
                    CapabilityTag(text: item.handwritingProfile, systemImage: "pencil.and.outline")
                }
                .padding(.top, 1)
            }

            Spacer(minLength: DS.Spacing.xs)

            VStack(alignment: .trailing, spacing: 6) {
                if isCurrentModel {
                    StatusBadgePill(title: "Selected", systemImage: "checkmark", tint: .accentColor)
                } else {
                    Button("Use Model") {
                        model.localOllamaModel = item.tag
                        model.commitAutoSave()
                        dismiss()
                    }
                    .controlSize(.small)
                }

                if canPullFromAdvisor {
                    Button("Use & Pull") {
                        model.localOllamaModel = item.tag
                        model.commitAutoSave()
                        dismiss()
                        Task {
                            await model.installOllamaModel()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func refreshOllamaStatus() async {
        isCheckingOllama = true
        let result = await model.fetchInstalledOllamaModels()
        queryResult = result
        isCheckingOllama = false
    }
}
