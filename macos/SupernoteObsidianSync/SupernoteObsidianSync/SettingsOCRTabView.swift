import SwiftUI

struct SettingsOCRTabView: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.section) {
            OCRProviderConfigurationView(model: model)

            CustomOCRInstructionsSectionView(model: model)

            SettingsGroup(
                "Annotated PDFs",
                icon: "doc.richtext",
                footer: "Applies when a PDF has a companion .pdf.mark file from Supernote."
            ) {
                SettingsGroupRow("Pages to Include") {
                    Picker(
                        "",
                        selection: Binding(
                            get: { model.selectedAnnotatedPDFPagesMode },
                            set: {
                                model.selectedAnnotatedPDFPagesMode = $0
                                model.commitAutoSave()
                            }
                        )
                    ) {
                        ForEach(AnnotatedPDFPagesMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 210, alignment: .trailing)
                }

                SettingsHairline(leadingInset: 14)

                SettingsGroupRow("Color Mode") {
                    Picker(
                        "",
                        selection: Binding(
                            get: { model.selectedAnnotatedPDFColorMode },
                            set: {
                                model.selectedAnnotatedPDFColorMode = $0
                                model.commitAutoSave()
                            }
                        )
                    ) {
                        ForEach(AnnotatedPDFColorMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 210, alignment: .trailing)
                }
            }
        }
    }
}

struct OCRProviderConfigurationView: View {
    @ObservedObject var model: SettingsViewModel
    @State private var showAdvancedModelSettings = false
    @State private var showMarkerGuide = false
    @State private var showModelAdvisor = false

    private var provider: OCRProvider {
        model.selectedOCRProvider
    }

    var body: some View {
        SettingsGroup("OCR Provider", icon: "text.viewfinder") {
            SettingsGroupRow("Provider", subtitle: provider.providerDescription) {
                Picker(
                    "",
                    selection: Binding(
                        get: { model.selectedOCRProvider },
                        set: {
                            model.selectedOCRProvider = $0
                            model.commitAutoSave()
                        }
                    )
                ) {
                    ForEach(OCRProvider.allCases) { item in
                        Text(item.displayName).tag(item)
                    }
                }
                .labelsHidden()
                .frame(width: 320)
            }

            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                TagFlowLayout(spacing: 6) {
                    ForEach(provider.capabilityTags, id: \.title) { tag in
                        CapabilityTag(text: tag.title, systemImage: tag.icon)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)

            SettingsHairline(leadingInset: 14)

            switch provider {
            case .mistral:
                mistralSettingsRows
            case .gemini, .claude, .openai:
                cloudVLMSettingsRows(for: provider)
            case .localOllama, .hybridMarkerOlmocr:
                localOllamaSettingsRows(isHybrid: provider == .hybridMarkerOlmocr)
            case .none:
                SettingsGroupRow(
                    "PDF Embed Mode",
                    subtitle: "Converts .note files into PDF attachments and creates a companion Markdown note without running OCR."
                ) {
                    EmptyView()
                }
            }
        }
    }

    // MARK: - Mistral

    @ViewBuilder
    private var mistralSettingsRows: some View {
        SettingsGroupRow(
            "Mistral API Key",
            subtitle: "Stored in .env with 0600 permissions"
        ) {
            HStack(spacing: DS.Spacing.xs) {
                AutoCommitSecureField(
                    placeholder: "MISTRAL_API_KEY",
                    text: $model.mistralApiKey,
                    onCommit: model.commitAutoSave
                )
                .frame(width: 240)

                Button("Get Key…") {
                    model.openMistralApiKeyPage()
                }
                .controlSize(.small)
            }
        }
    }

    // MARK: - Cloud VLM

    @ViewBuilder
    private func cloudVLMSettingsRows(for provider: OCRProvider) -> some View {
        let keyBinding = cloudApiKeyBinding(for: provider)

        SettingsGroupRow(
            provider.apiKeyFieldLabel,
            subtitle: model.hasCloudApiKeyFromEnvironmentOnly(for: provider)
                ? "Using \(provider.apiKeyEnvVarName) from environment / .env"
                : "Stored locally (0600). Fallback: \(provider.apiKeyEnvVarName)"
        ) {
            HStack(spacing: DS.Spacing.xs) {
                Group {
                    if model.showCloudApiKey {
                        AutoCommitTextField(
                            placeholder: provider.apiKeyFieldLabel,
                            text: keyBinding,
                            monospaced: true,
                            onCommit: model.commitAutoSave
                        )
                    } else {
                        AutoCommitSecureField(
                            placeholder: provider.apiKeyFieldLabel,
                            text: keyBinding,
                            onCommit: model.commitAutoSave
                        )
                    }
                }
                .frame(width: 230)

                Button {
                    model.showCloudApiKey.toggle()
                } label: {
                    Image(systemName: model.showCloudApiKey ? "eye.slash" : "eye")
                        .font(.system(size: 13))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(model.showCloudApiKey ? "Hide API key" : "Show API key")
            }
        }

        SettingsHairline(leadingInset: 14)

        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            Text("Primary Model")
                .font(.system(size: 13, weight: .medium))

            TagFlowLayout(spacing: 6) {
                ForEach(provider.cloudModelPresets) { preset in
                    let isSelected = model.effectiveCloudModel(for: provider) == preset.modelId
                    Button {
                        model.ocrModel = preset.modelId
                        model.commitAutoSave()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 11))
                                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                            Text(preset.modelId)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular, design: .monospaced))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.05))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                .strokeBorder(
                                    isSelected ? Color.accentColor.opacity(0.45) : Color(nsColor: .separatorColor).opacity(0.45),
                                    lineWidth: DS.hairline
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .help(preset.label)
                }
            }

            HStack(spacing: DS.Spacing.xs) {
                AutoCommitTextField(
                    placeholder: "Custom model ID (default: \(provider.defaultCloudModel))",
                    text: $model.ocrModel,
                    monospaced: true,
                    onCommit: model.commitAutoSave
                )

                if !model.availableCloudModels.isEmpty {
                    Picker(
                        "",
                        selection: Binding(
                            get: { model.effectiveCloudModel(for: provider) },
                            set: {
                                model.ocrModel = $0
                                model.commitAutoSave()
                            }
                        )
                    ) {
                        ForEach(model.availableCloudModels, id: \.self) { modelId in
                            Text(modelId).tag(modelId)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 210)
                }
            }
            .padding(.top, 2)

            if !model.loadAvailableModelsMessage.isEmpty {
                let tone: SettingsInlineBanner.Tone = model.loadAvailableModelsSucceeded == true
                    ? .success
                    : (model.loadAvailableModelsSucceeded == false ? .error : .warning)
                SettingsInlineBanner(message: model.loadAvailableModelsMessage, tone: tone)
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)

        SettingsHairline(leadingInset: 14)

        SettingsGroupRow(
            "Reasoning Effort",
            subtitle: "Low keeps OCR fast and minimizes thinking tokens"
        ) {
            Picker(
                "",
                selection: Binding(
                    get: { model.selectedOCRReasoningEffort },
                    set: {
                        model.selectedOCRReasoningEffort = $0
                        model.commitAutoSave()
                    }
                )
            ) {
                ForEach(OCRReasoningEffort.allCases) { effort in
                    Text(effort.displayName).tag(effort)
                }
            }
            .labelsHidden()
            .frame(width: 140)
        }

        SettingsHairline(leadingInset: 14)

        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            HStack(spacing: DS.Spacing.xs) {
                Button("Test Connection") {
                    Task { await model.testCloudProviderConnection() }
                }
                .disabled(model.isTestingCloudConnection || model.isLoadingAvailableModels)

                Button("Load Available Models") {
                    Task { await model.loadAvailableCloudModels() }
                }
                .disabled(model.isTestingCloudConnection || model.isLoadingAvailableModels)

                if model.isTestingCloudConnection || model.isLoadingAvailableModels {
                    ProgressView()
                        .controlSize(.small)
                }

                Spacer()
            }

            if !model.cloudConnectionTestMessage.isEmpty {
                let tone: SettingsInlineBanner.Tone = model.cloudConnectionTestSucceeded == true
                    ? .success
                    : (model.cloudConnectionTestSucceeded == false ? .error : .info)
                SettingsInlineBanner(message: model.cloudConnectionTestMessage, tone: tone)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func cloudApiKeyBinding(for provider: OCRProvider) -> Binding<String> {
        switch provider {
        case .gemini: return $model.geminiApiKey
        case .claude: return $model.anthropicApiKey
        case .openai: return $model.openaiApiKey
        case .mistral, .localOllama, .hybridMarkerOlmocr, .none: return $model.mistralApiKey
        }
    }

    // MARK: - Local Ollama / Local Ollama + Visuals

    @ViewBuilder
    private func localOllamaSettingsRows(isHybrid: Bool) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            HStack(spacing: 8) {
                Text("Primary Model")
                    .font(.system(size: 13, weight: .medium))

                Button {
                    showModelAdvisor = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "questionmark.circle")
                            .font(.system(size: 11.5))
                        Text("Which model fits my Mac?")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .help("Compare supported Ollama vision models for your Mac's RAM")

                Spacer()

                AutoCommitTextField(
                    placeholder: "qwen3.5:9b",
                    text: $model.localOllamaModel,
                    monospaced: true,
                    onCommit: model.commitAutoSave
                )
                .frame(width: 220)
            }
            .sheet(isPresented: $showModelAdvisor) {
                LocalModelAdvisorSheet(model: model)
            }

            TagFlowLayout(spacing: 6) {
                ollamaPresetButton(
                    id: "qwen3.5:9b",
                    label: "qwen3.5:9b (Recommended · 16 GB)"
                )
                ollamaPresetButton(
                    id: "qwen3-vl:8b-instruct",
                    label: "qwen3-vl:8b-instruct (Legacy 8B)"
                )
            }

            if model.isQwen3VLThinkingModelWarning {
                SettingsInlineBanner(
                    message: "'\(model.localOllamaModelName)' is a thinking variant that can spend all output tokens before returning text. Switch to 'qwen3.5:9b' or 'qwen3-vl:8b-instruct'.",
                    tone: .warning,
                    actionTitle: "Switch to qwen3.5:9b",
                    action: {
                        model.localOllamaModel = "qwen3.5:9b"
                        model.commitAutoSave()
                    }
                )
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)

        SettingsHairline(leadingInset: 14)

        SettingsGroupRow(
            "Unload Model After Each Note",
            subtitle: isHybrid
                ? "Recommended on 16 GB Macs to free memory before Marker and after each note"
                : "Recommended on 16 GB Macs to free unified memory between notes"
        ) {
            Toggle(
                "",
                isOn: Binding(
                    get: { model.localOllamaUnloadAfterNote },
                    set: {
                        model.localOllamaUnloadAfterNote = $0
                        model.commitAutoSave()
                    }
                )
            )
            .toggleStyle(.switch)
            .labelsHidden()
        }

        SettingsHairline(leadingInset: 14)

        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            HStack(spacing: DS.Spacing.xs) {
                Button("Check Local Setup") {
                    Task { await model.checkLocalOCRDependencies() }
                }
                .disabled(model.isRunningLocalOCRCommand)

                Button("Install Model") {
                    Task { await model.installOllamaModel() }
                }
                .disabled(model.isRunningLocalOCRCommand)

                if isHybrid {
                    Button("Install Marker") {
                        Task { await model.installMarker() }
                    }
                    .disabled(model.isRunningLocalOCRCommand)
                }

                Button("Download Ollama…") {
                    model.openOllamaDownloadPage()
                }

                Spacer()
            }

            if model.isInstallingOllamaModel {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Pulling Ollama model…")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let progress = model.ollamaInstallProgress {
                            Text("\(Int((progress * 100).rounded()))%")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let progress = model.ollamaInstallProgress {
                        ProgressView(value: progress, total: 1.0)
                            .progressViewStyle(.linear)
                    } else {
                        ProgressView()
                            .progressViewStyle(.linear)
                    }
                }
                .padding(.top, 2)
            } else if model.isRunningLocalOCRCommand {
                HStack(spacing: DS.Spacing.xs) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Running check…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }

            if !model.localOCRStatusMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(model.localOCRStatusMessage)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                            .fill(Color(nsColor: .textBackgroundColor).opacity(0.75))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: DS.hairline)
                    )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)

        SettingsHairline(leadingInset: 14)

        SettingsDisclosureSection("Advanced Model Settings", isExpanded: $showAdvancedModelSettings) {
            SettingsGroupRow("Ollama URL") {
                    AutoCommitTextField(
                        placeholder: "http://localhost:11434/api/generate",
                        text: $model.localOllamaURL,
                        monospaced: true,
                        onCommit: model.commitAutoSave
                    )
                    .frame(width: 260)
                }

                SettingsHairline(leadingInset: 14)

                VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Fallback Ollama Model")
                                .font(.system(size: 13, weight: .medium))
                            Text("Retries dense pages that hit repetition loops or token limits")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        AutoCommitTextField(
                            placeholder: "Optional (e.g. gemma4:12b)",
                            text: $model.localOllamaFallbackModel,
                            monospaced: true,
                            onCommit: model.commitAutoSave
                        )
                        .frame(width: 220)
                    }

                    HStack(spacing: 6) {
                        Button("gemma4:12b") {
                            model.localOllamaFallbackModel = "gemma4:12b"
                            model.commitAutoSave()
                        }
                        .controlSize(.small)

                        if !model.localOllamaFallbackModelName.isEmpty {
                            Button("Clear") {
                                model.localOllamaFallbackModel = ""
                                model.commitAutoSave()
                            }
                            .controlSize(.small)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                SettingsHairline(leadingInset: 14)

                SettingsGroupRow("Context Size (num_ctx)") {
                    AutoCommitTextField(
                        placeholder: "16384",
                        text: $model.localOllamaNumCtx,
                        monospaced: true,
                        onCommit: model.commitAutoSave
                    )
                    .frame(width: 110)
                }

                if isHybrid {
                    SettingsHairline(leadingInset: 14)

                    SettingsGroupRow(
                        "Marker Command",
                        subtitle: "Absolute path to marker_single recommended"
                    ) {
                        AutoCommitTextField(
                            placeholder: "marker_single",
                            text: $model.hybridMarkerCommand,
                            monospaced: true,
                            onCommit: model.commitAutoSave
                        )
                        .frame(width: 260)
                    }

                    SettingsHairline(leadingInset: 14)

                SettingsDisclosureSection(
                    "Marker Installation Guide",
                    isExpanded: $showMarkerGuide,
                    showContentHairline: false
                ) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Install Marker manually in a dedicated Python 3.12 virtual environment:")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)

                        Text("""
                        cd ~/supernote-obsidian-sync
                        /opt/homebrew/bin/python3.12 -m venv .venv-marker-ocr
                        source .venv-marker-ocr/bin/activate
                        python -m pip install --upgrade pip && python -m pip install marker-pdf
                        """)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                .fill(Color(nsColor: .textBackgroundColor).opacity(0.75))
                        )
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }
            }
        }
    }

    private func ollamaPresetButton(id: String, label: String) -> some View {
        let isSelected = model.localOllamaModelName == id
        return Button {
            model.localOllamaModel = id
            model.commitAutoSave()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                Text(label)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.45) : Color(nsColor: .separatorColor).opacity(0.45),
                        lineWidth: DS.hairline
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Custom OCR Instructions Section

struct CustomOCRInstructionsSectionView: View {
    @ObservedObject var model: SettingsViewModel

    private var provider: OCRProvider {
        model.selectedOCRProvider
    }

    var body: some View {
        Group {
            if provider == .none {
                SettingsGroup("Custom OCR Instructions", icon: "text.bubble") {
                    SettingsGroupRow(
                        "Not Used in PDF Embed Mode",
                        subtitle: "OCR is disabled. Switch to Local Ollama or a Cloud VLM provider to apply custom prompt instructions."
                    ) {
                        StatusBadgePill(
                            title: "OCR Off",
                            systemImage: "text.badge.xmark",
                            tint: .secondary
                        )
                    }
                }
            } else if provider == .mistral {
                SettingsGroup(
                    "Custom OCR Instructions",
                    icon: "text.bubble",
                    footer: "Mistral OCR (/v1/ocr) does not accept free-form custom prompt rules for page Markdown."
                ) {
                    SettingsInlineBanner(
                        message: "Custom OCR Instruction tabs are hidden because Mistral /v1/ocr does not accept transcription prompts.",
                        tone: .info
                    )
                    .padding(14)
                }
            } else {
                SettingsGroup(
                    "Custom OCR Instructions",
                    icon: "text.bubble",
                    footer: "Checked instruction tabs are appended to every OCR prompt for Local Ollama and Cloud VLM providers.",
                    headerTrailing: {
                        instructionHeaderActions
                    }
                ) {
                    if !model.customOCRInstructions.isEmpty {
                        instructionTabBar
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(Color.primary.opacity(0.025))

                        SettingsHairline()
                    }

                    if let activeItem = model.selectedCustomOCRInstruction {
                        let activeID = activeItem.id

                        VStack(alignment: .leading, spacing: 0) {
                            SettingsGroupRow(
                                "Active in OCR Runs",
                                subtitle: activeItem.enabled
                                    ? "Included in OCR prompts for this provider"
                                    : "Paused — kept saved for editing, excluded from OCR"
                            ) {
                                HStack(spacing: DS.Spacing.xs) {
                                    Toggle(
                                        "",
                                        isOn: Binding(
                                            get: {
                                                SafeCollectionHelper.value(
                                                    for: activeID,
                                                    in: model.customOCRInstructions,
                                                    keyPath: \.enabled,
                                                    default: false
                                                )
                                            },
                                            set: { newValue in
                                                if SafeCollectionHelper.setValue(
                                                    newValue,
                                                    for: activeID,
                                                    in: &model.customOCRInstructions,
                                                    keyPath: \.enabled
                                                ) {
                                                    model.commitAutoSave()
                                                }
                                            }
                                        )
                                    )
                                    .toggleStyle(.switch)
                                    .labelsHidden()

                                    Button("Export…") {
                                        if let current = model.customOCRInstructions.first(where: { $0.id == activeID }) {
                                            model.exportCustomOCRInstruction(current)
                                        }
                                    }
                                    .controlSize(.small)

                                    Button(role: .destructive) {
                                        NSApp.keyWindow?.makeFirstResponder(nil)
                                        if let current = model.customOCRInstructions.first(where: { $0.id == activeID }) {
                                            model.removeCustomOCRInstruction(current)
                                        }
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 12))
                                    }
                                    .buttonStyle(.borderless)
                                    .foregroundStyle(.red)
                                    .help("Remove instruction tab")
                                }
                            }

                            SettingsHairline(leadingInset: 14)

                            SettingsGroupRow("Instruction Name") {
                                AutoCommitTextField(
                                    placeholder: "Instruction title",
                                    text: Binding(
                                        get: {
                                            SafeCollectionHelper.value(
                                                for: activeID,
                                                in: model.customOCRInstructions,
                                                keyPath: \.name,
                                                default: ""
                                            )
                                        },
                                        set: { newValue in
                                            _ = SafeCollectionHelper.setValue(
                                                newValue,
                                                for: activeID,
                                                in: &model.customOCRInstructions,
                                                keyPath: \.name
                                            )
                                        }
                                    ),
                                    onCommit: model.commitAutoSave
                                )
                                .frame(width: 260)
                            }

                            SettingsHairline(leadingInset: 14)

                            VStack(alignment: .leading, spacing: 6) {
                                Text("Prompt")
                                    .font(.system(size: 13, weight: .medium))

                                AutoCommitTextEditor(
                                    text: Binding(
                                        get: {
                                            SafeCollectionHelper.value(
                                                for: activeID,
                                                in: model.customOCRInstructions,
                                                keyPath: \.instruction,
                                                default: ""
                                            )
                                        },
                                        set: { newValue in
                                            _ = SafeCollectionHelper.setValue(
                                                newValue,
                                                for: activeID,
                                                in: &model.customOCRInstructions,
                                                keyPath: \.instruction
                                            )
                                        }
                                    ),
                                    onCommit: model.commitAutoSave
                                )
                                .frame(minHeight: 96)
                                .padding(6)
                                .background(
                                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                        .fill(Color(nsColor: .textBackgroundColor))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: DS.hairline)
                                )
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                        }
                        .id(activeID)
                    } else {
                        SettingsGroupRow(
                            "No Custom Instructions",
                            subtitle: "Click + New or Load… to add a custom prompt tab."
                        ) {
                            EmptyView()
                        }
                    }
                }
            }
        }
    }

    private var instructionHeaderActions: some View {
        HStack(spacing: 6) {
            Button {
                model.addCustomOCRInstruction()
            } label: {
                Label("New", systemImage: "plus")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Menu {
                Section("Example Prompts (Inactive)") {
                    ForEach(CustomOCRInstructionItem.defaultExamplePrompts) { preset in
                        Button(preset.name) {
                            model.loadExampleOCRInstruction(preset)
                        }
                    }
                }
                Divider()
                Button("Import from File…") {
                    model.importCustomOCRInstruction()
                }
            } label: {
                Label("Load…", systemImage: "square.and.arrow.down")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .controlSize(.small)
            .fixedSize()
            .help("Load a built-in example prompt or import a saved .json or .txt file")
        }
    }

    private var instructionTabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.customOCRInstructions) { item in
                    let isSelected = model.selectedCustomOCRInstruction?.id == item.id
                    let tabTitle = item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "Unnamed Instruction"
                        : item.name

                    Button {
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        model.selectedInstructionID = item.id
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: item.enabled ? "checkmark.circle.fill" : "circle.dashed")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(item.enabled ? Color.green : Color.secondary.opacity(0.7))

                            Text(tabTitle)
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(item.enabled ? .primary : .secondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                .fill(
                                    isSelected
                                        ? Color(nsColor: .controlBackgroundColor)
                                        : Color.primary.opacity(0.04)
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                .strokeBorder(
                                    isSelected
                                        ? Color.primary.opacity(0.32)
                                        : Color(nsColor: .separatorColor).opacity(0.45),
                                    lineWidth: isSelected ? 1.0 : DS.hairline
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .help("\(tabTitle) — \(item.enabled ? "Active in OCR" : "Paused") (click to inspect or edit)")
                }
            }
        }
    }
}
