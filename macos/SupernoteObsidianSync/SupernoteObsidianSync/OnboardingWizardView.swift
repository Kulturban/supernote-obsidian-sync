import SwiftUI
import AppKit
import Combine

// MARK: - Onboarding Wizard Window Controller

@MainActor
final class OnboardingWizardWindowController: NSWindowController, NSWindowDelegate {
    static let shared = OnboardingWizardWindowController()

    private let model = SettingsViewModel()
    private let wizardState = OnboardingWizardState()

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 520),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Supsidian Setup Assistant"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 620, height: 520)
        window.maxSize = NSSize(width: 620, height: 520)
        window.center()

        super.init(window: window)
        window.delegate = self

        let rootView = OnboardingWizardView(
            model: model,
            wizardState: wizardState,
            onFinish: { [weak self] in
                self?.finishAndClose()
            }
        )
        window.contentView = NSHostingView(rootView: rootView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        model.load()
        wizardState.reset(for: model)
        window?.center()
        AppWindowLifecycleManager.shared.present(window)
    }

    private func finishAndClose() {
        window?.makeFirstResponder(nil)
        model.save(showFeedback: false)
        NotificationCenter.default.post(name: .supsidianSettingsDidChange, object: nil)
        window?.close()
    }

    func windowDidMiniaturize(_ notification: Notification) {
        AppWindowLifecycleManager.shared.windowDidMiniaturize(window)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        AppWindowLifecycleManager.shared.windowDidDeminiaturize(window)
    }

    func windowWillClose(_ notification: Notification) {
        window?.makeFirstResponder(nil)
        model.flushPendingChangesOnClose()
        AppWindowLifecycleManager.shared.windowWillClose(window)
    }
}

// MARK: - Wizard State

enum OnboardingWizardStep: Int, CaseIterable, Identifiable {
    case welcome = 0
    case converter = 1
    case folders = 2
    case ocr = 3
    case allSet = 4

    var id: Int { rawValue }

    var headerTitle: String {
        switch self {
        case .welcome: return "Welcome"
        case .converter: return "Step 1 of 3 · Local PDF Converter"
        case .folders: return "Step 2 of 3 · Supernote & Obsidian"
        case .ocr: return "Step 3 of 3 · Handwriting OCR"
        case .allSet: return "All Set"
        }
    }
}

enum WizardOCRCategory: String, CaseIterable, Identifiable {
    case localOllama
    case cloud
    case pdfOnly

    var id: String { rawValue }
}

@MainActor
final class OnboardingWizardState: ObservableObject {
    @Published var currentStep: OnboardingWizardStep = .welcome
    @Published var ocrCategory: WizardOCRCategory = .localOllama
    @Published var selectedCloudProvider: OCRProvider = .gemini
    @Published var draftSupernoteFolder: String = ""
    @Published var draftObsidianFolder: String = "Supernote"
    @Published var didCustomizeObsidianFolder: Bool = false
    @Published var ollamaCheckResult: OllamaModelQueryResult? = nil
    @Published var isCheckingOllama: Bool = false
    @Published var isCheckingConverter: Bool = false
    @Published var showManualConverterOverride: Bool = false
    @Published var showCloudKeyPlaintext: Bool = false

    func reset(for model: SettingsViewModel) {
        currentStep = .welcome
        showManualConverterOverride = false
        showCloudKeyPlaintext = false
        ollamaCheckResult = nil

        switch model.selectedOCRProvider {
        case .localOllama, .hybridMarkerOlmocr:
            ocrCategory = .localOllama
        case .gemini, .claude, .openai, .mistral:
            ocrCategory = .cloud
            selectedCloudProvider = model.selectedOCRProvider
        case .none:
            ocrCategory = .pdfOnly
        }

        draftSupernoteFolder = ""
        draftObsidianFolder = "Supernote"
        didCustomizeObsidianFolder = false
    }
}

// MARK: - Onboarding Wizard View

struct OnboardingWizardView: View {
    @ObservedObject var model: SettingsViewModel
    @ObservedObject var wizardState: OnboardingWizardState
    let onFinish: () -> Void

    private let hardwareProfile = MacHardwareProfile.current()

    private var recommendedOllamaTag: String {
        LocalModelCatalog.recommendations(for: hardwareProfile.recommendedTier)
            .first(where: \.isTopPickForTier)?.tag
            ?? "qwen3.5:9b"
    }

    private var activeOllamaTag: String {
        let configured = model.localOllamaModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return configured.isEmpty ? recommendedOllamaTag : configured
    }

    private var toolIsValid: Bool {
        let trimmed = model.supernoteToolPath.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && FileManager.default.isExecutableFile(atPath: trimmed)
    }

    private var detectedSupernotePathIfAvailable: String? {
        let candidate = model.suggestedSupernoteFolderPath
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: candidate, isDirectory: &isDir), isDir.boolValue {
            return candidate
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            wizardHeader

            if wizardState.currentStep != .welcome {
                SettingsHairline()
            }

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: DS.Spacing.md) {
                    stepBody
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            SettingsHairline()
            wizardFooter
        }
        .frame(width: 620, height: 520)
        .background(
            VisualEffectBackground(material: .underWindowBackground, blendingMode: .behindWindow)
                .ignoresSafeArea()
        )
        .animation(.easeInOut(duration: 0.18), value: wizardState.currentStep)
    }

    // MARK: - Header & Progress

    private var wizardHeader: some View {
        HStack(spacing: 12) {
            // Reserve room for macOS traffic lights
            Spacer()
                .frame(width: 68)

            if wizardState.currentStep != .welcome {
                Text(wizardState.currentStep.headerTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 6) {
                ForEach([OnboardingWizardStep.converter, .folders, .ocr], id: \.rawValue) { step in
                    let isActive = wizardState.currentStep == step
                    let isDone = wizardState.currentStep.rawValue > step.rawValue
                    Capsule()
                        .fill(
                            isDone
                                ? Color.green
                                : (isActive ? Color.accentColor : Color.secondary.opacity(0.25))
                        )
                        .frame(width: isActive ? 22 : 8, height: 6)
                }
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 44)
    }

    // MARK: - Step Routing

    @ViewBuilder
    private var stepBody: some View {
        switch wizardState.currentStep {
        case .welcome:
            welcomeStep
        case .converter:
            converterStep
        case .folders:
            foldersStep
        case .ocr:
            ocrStep
        case .allSet:
            allSetStep
        }
    }

    // MARK: - Step 0: Welcome

    private var welcomeStep: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 4)

            VStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: Color.black.opacity(0.14), radius: 8, y: 3)

                Text("Welcome to Supsidian")
                    .font(.system(size: 24, weight: .bold))

                Text("Turn handwritten Supernote notebooks into clean, searchable Obsidian Markdown — locally or with your own OCR provider.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsGroup {
                welcomeHighlightRow(
                    icon: "doc.text.viewfinder",
                    tint: .accentColor,
                    title: "Clean Markdown & Outlines",
                    subtitle: "Preserves headings, lists, tables, tasks, and hand-drawn sketches."
                )
                SettingsHairline(leadingInset: 50)
                welcomeHighlightRow(
                    icon: "lock.shield",
                    tint: .green,
                    title: "Local-First & Private",
                    subtitle: "Run OCR completely on-device with Ollama, or connect Gemini, Claude, OpenAI, or Mistral."
                )
                SettingsHairline(leadingInset: 50)
                welcomeHighlightRow(
                    icon: "crop",
                    tint: .purple,
                    title: "Incremental Sync & Edit Studio",
                    subtitle: "Only modified pages are re-processed, with manual sketch & ignore regions."
                )
            }
            .frame(maxWidth: 520)

            Spacer(minLength: 4)
        }
        .frame(maxWidth: .infinity)
    }

    private func welcomeHighlightRow(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String
    ) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(tint.opacity(0.13))
                    .frame(width: 30, height: 30)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Step 1: Local PDF Converter

    private var converterStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Local PDF Converter")
                    .font(.system(size: 20, weight: .bold))
                Text("Supernote stores notebooks in a proprietary .note format that Obsidian and OCR models cannot read directly. Supsidian uses supernote-tool locally on your Mac to convert .note files into PDFs and page images for OCR, Sync Edit Studio previews, and embedded PDFs.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsGroup {
                SettingsGroupRow(
                    "supernote-tool",
                    subtitle: toolIsValid
                        ? PathDisplayHelper.abbreviatedPath(model.supernoteToolPath)
                        : "Not detected automatically yet"
                ) {
                    HStack(spacing: 8) {
                        if wizardState.isCheckingConverter {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            StatusBadgePill(
                                title: toolIsValid ? "Ready" : "Not Found",
                                systemImage: toolIsValid ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                                tint: toolIsValid ? .green : .orange
                            )
                        }

                        Button("Check Again") {
                            runSilentConverterAutoDetect()
                        }
                        .controlSize(.small)
                        .disabled(wizardState.isCheckingConverter)
                    }
                }

                if !toolIsValid {
                    SettingsHairline(leadingInset: 14)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("How to install supernote-tool")
                            .font(.system(size: 12.5, weight: .semibold))

                        Text("Install via pipx or Homebrew in Terminal, then click Check Again:")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            Text("pipx install supernotelib")
                                .font(.system(size: 11.5, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(Color(nsColor: .textBackgroundColor).opacity(0.85))
                                )

                            Button("Install Guide…") {
                                model.openSupernoteToolHelp()
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(14)
                }

                SettingsHairline(leadingInset: 14)

                SettingsDisclosureSection("Choose manually…", isExpanded: $wizardState.showManualConverterOverride) {
                    PathChipRow(
                        "Executable Path",
                        subtitle: "Select a custom supernote-tool binary",
                        path: model.supernoteToolPath,
                        placeholder: "/opt/homebrew/bin/supernote-tool",
                        icon: "terminal.fill",
                        onChoose: model.chooseSupernoteTool
                    )
                }
            }
        }
        .onAppear {
            if !toolIsValid {
                runSilentConverterAutoDetect()
            }
        }
    }

    private func runSilentConverterAutoDetect() {
        wizardState.isCheckingConverter = true
        model.autoDetectSupernoteTool()
        // Avoid showing a harsh red error banner inside the wizard step
        model.statusIsError = false
        model.statusMessage = ""
        wizardState.isCheckingConverter = false
    }

    // MARK: - Step 2: Connect Supernote & Obsidian

    private var foldersStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Connect Supernote & Obsidian")
                    .font(.system(size: 20, weight: .bold))
                Text("Choose your default Obsidian vault and connect your Supernote folder. You can add more folders or target additional vaults anytime in Settings → Folders.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsGroup("Default Obsidian Vault") {
                PathChipRow(
                    "Vault Location",
                    subtitle: "Root folder of your main Obsidian vault",
                    path: model.vaultDir,
                    placeholder: "Choose your Obsidian vault",
                    icon: "square.stack.3d.up.fill",
                    onChoose: model.chooseVaultFolder
                )
            }

            if !model.notebooks.isEmpty {
                // Non-destructive mode: preserve all existing configured folders & vaults!
                SettingsGroup(
                    "Existing Folder Mappings (\(model.notebooks.count))",
                    footer: "Your existing folder mappings and custom vaults are preserved. Manage or edit them anytime in Settings → Folders."
                ) {
                    ForEach(Array(model.notebooks.enumerated()), id: \.element.id) { idx, notebook in
                        if idx > 0 {
                            SettingsHairline(leadingInset: 14)
                        }
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(.green)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(notebook.name.isEmpty ? "Unnamed Folder" : notebook.name)
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("\(PathDisplayHelper.abbreviatedPath(notebook.source_dir))  →  \(notebook.obsidian_note_folder)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                    }

                    SettingsHairline(leadingInset: 14)

                    SettingsGroupRow("Add Another Folder", subtitle: "Optional — add another Supernote folder now") {
                        Button("Add Folder…") {
                            model.addNotebook()
                        }
                        .controlSize(.small)
                    }
                }
            } else {
                SettingsGroup(
                    "First Synced Folder",
                    footer: "Tip: Sync once in the Supernote Partner Mac app so your local Note folder is available."
                ) {
                    PathChipRow(
                        "Supernote Folder",
                        subtitle: "Local folder synced by Supernote Partner",
                        path: wizardState.draftSupernoteFolder,
                        placeholder: "Choose Supernote folder",
                        icon: "folder.fill",
                        onChoose: chooseDraftSupernoteFolder
                    )

                    if let detectedPath = detectedSupernotePathIfAvailable,
                       wizardState.draftSupernoteFolder != detectedPath {
                        SettingsHairline(leadingInset: 14)
                        SettingsGroupRow(
                            "Detected Supernote Partner Folder",
                            subtitle: PathDisplayHelper.abbreviatedPath(detectedPath)
                        ) {
                            Button("Use Detected") {
                                applyDraftSupernotePath(detectedPath)
                            }
                            .controlSize(.small)
                        }
                    }

                    SettingsHairline(leadingInset: 14)

                    SettingsGroupRow(
                        "Obsidian Target Folder",
                        subtitle: "Subfolder inside your vault (or choose another vault)"
                    ) {
                        HStack(spacing: 8) {
                            TextField("Supernote", text: $wizardState.draftObsidianFolder)
                                .textFieldStyle(.roundedBorder)
                                .frame(minWidth: 140, maxWidth: 210)
                                .onChange(of: wizardState.draftObsidianFolder) { _, _ in
                                    wizardState.didCustomizeObsidianFolder = true
                                }

                            Button("Choose…") {
                                chooseDraftObsidianFolder()
                            }
                            .controlSize(.regular)
                            .fixedSize(horizontal: true, vertical: false)
                            .layoutPriority(1)
                        }
                    }
                }
            }
        }
    }

    private func applyDraftSupernotePath(_ path: String) {
        wizardState.draftSupernoteFolder = path
        let folderName = URL(fileURLWithPath: path).lastPathComponent
        if !wizardState.didCustomizeObsidianFolder && !folderName.isEmpty {
            wizardState.draftObsidianFolder = folderName
        }
    }

    private func chooseDraftSupernoteFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Supernote Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if let detected = detectedSupernotePathIfAvailable {
            panel.directoryURL = URL(fileURLWithPath: detected)
        }
        if panel.runModal() == .OK, let url = panel.url {
            var resolved = url
            if resolved.lastPathComponent == "Supernote" {
                let noteURL = resolved.appendingPathComponent("Note")
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: noteURL.path, isDirectory: &isDir), isDir.boolValue {
                    resolved = noteURL
                }
            }
            applyDraftSupernotePath(resolved.path)
        }
    }

    private func chooseDraftObsidianFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Obsidian Destination Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if !model.vaultDir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            panel.directoryURL = URL(fileURLWithPath: model.vaultDir)
        }
        if panel.runModal() == .OK, let url = panel.url {
            let formatted = VaultPathResolver.formatStoredFolderPath(
                chosenURL: url,
                defaultVaultDir: model.vaultDir,
                allowDotForVaultRoot: true
            )
            wizardState.draftObsidianFolder = formatted
            wizardState.didCustomizeObsidianFolder = true
        }
    }

    private func commitDraftFolderIfNeeded() {
        guard model.notebooks.isEmpty else { return }
        let trimmedSource = wizardState.draftSupernoteFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSource.isEmpty else { return }

        let folderName = URL(fileURLWithPath: trimmedSource).lastPathComponent
        let safeName = folderName.isEmpty ? "Supernote" : folderName
        let trimmedTarget = wizardState.draftObsidianFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetFolder = trimmedTarget.isEmpty ? safeName : trimmedTarget
        let slug = safeName.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "_" }
        let cleanSlug = String(slug).split(separator: "_").filter { !$0.isEmpty }.joined(separator: "_")
        let stateFile = "processed_\(cleanSlug.isEmpty ? "notebook" : cleanSlug).json"

        let newNotebook = NotebookConfig(
            name: safeName,
            source_dir: trimmedSource,
            obsidian_note_folder: targetFolder,
            attachment_folder: "Attachments/Supernote/\(safeName)",
            state_file: stateFile
        )
        model.notebooks = [newNotebook]
        model.selectedNotebookID = newNotebook.id
        model.save(showFeedback: false)
    }

    // MARK: - Step 3: OCR Mode

    private var ocrStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Choose OCR Mode")
                    .font(.system(size: 20, weight: .bold))
                Text("Decide how Supsidian should convert your handwriting into Markdown text. You can change this anytime in Settings → OCR.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 10) {
                ocrModeCard(
                    category: .localOllama,
                    icon: "lock.shield.fill",
                    tint: .green,
                    title: "Local & Private (Ollama)",
                    badge: "Recommended",
                    subtitle: "100% on-device via Ollama. Zero cloud uploads, zero API costs."
                ) {
                    localOllamaCardDetails
                }

                ocrModeCard(
                    category: .cloud,
                    icon: "cloud.fill",
                    tint: .blue,
                    title: "Cloud OCR",
                    badge: nil,
                    subtitle: "Use your own API key with Gemini, Claude, OpenAI, or Mistral."
                ) {
                    cloudOCRCardDetails
                }

                ocrModeCard(
                    category: .pdfOnly,
                    icon: "doc.richtext.fill",
                    tint: .secondary,
                    title: "PDF Only (No OCR)",
                    badge: nil,
                    subtitle: "Embeds converted PDFs into Obsidian notes without text recognition."
                ) {
                    EmptyView()
                }
            }
        }
        .onAppear {
            if wizardState.ocrCategory == .localOllama && wizardState.ollamaCheckResult == nil {
                Task { await refreshOllamaStatus() }
            }
        }
    }

    @ViewBuilder
    private func ocrModeCard<Details: View>(
        category: WizardOCRCategory,
        icon: String,
        tint: Color,
        title: String,
        badge: String?,
        subtitle: String,
        @ViewBuilder details: () -> Details
    ) -> some View {
        let isSelected = wizardState.ocrCategory == category

        VStack(alignment: .leading, spacing: 0) {
            Button {
                selectOCRCategory(category)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)

                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 22)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(title)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.primary)

                            if let badge {
                                Text(badge)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        Capsule().fill(Color.accentColor.opacity(0.14))
                                    )
                            }
                        }

                        Text(subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer()
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isSelected {
                details()
            }
        }
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.06) : Color(nsColor: .controlBackgroundColor).opacity(0.62))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.accentColor.opacity(0.55) : Color(nsColor: .separatorColor).opacity(0.6),
                    lineWidth: isSelected ? 1.2 : DS.hairline
                )
        )
    }

    @ViewBuilder
    private var localOllamaCardDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsHairline(leadingInset: 12)

            HStack(spacing: 8) {
                Text("\(hardwareProfile.memoryLabel) · \(hardwareProfile.architectureLabel)")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)

                Spacer()

                Text("Recommended: \(recommendedOllamaTag)")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary)
            }

            if wizardState.isCheckingOllama {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Checking Ollama status…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            } else if let result = wizardState.ollamaCheckResult {
                switch result {
                case .available(let installed):
                    let targetTag = activeOllamaTag
                    if LocalModelCatalog.isModelInstalled(targetTag, installedModels: installed) {
                        HStack(spacing: 8) {
                            StatusBadgePill(title: "Ollama & \(targetTag) Ready", systemImage: "checkmark.circle.fill", tint: .green)
                            Spacer()
                            Button("Refresh") {
                                Task { await refreshOllamaStatus() }
                            }
                            .controlSize(.small)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                StatusBadgePill(title: "Ollama Running · Model Missing", systemImage: "arrow.down.circle", tint: .orange)
                                Spacer()
                                Button("Pull \(recommendedOllamaTag)") {
                                    model.localOllamaModel = recommendedOllamaTag
                                    model.commitAutoSave()
                                    Task {
                                        await model.installOllamaModel()
                                        await refreshOllamaStatus()
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(model.isInstallingOllamaModel)
                            }

                            if model.isInstallingOllamaModel {
                                if let progress = model.ollamaInstallProgress {
                                    ProgressView(value: progress, total: 1.0)
                                        .progressViewStyle(.linear)
                                } else {
                                    ProgressView()
                                        .progressViewStyle(.linear)
                                }
                            }

                            Text("You can pull now or click Continue and download models later in Settings → OCR.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }

                case .ollamaNotRunning:
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            StatusBadgePill(title: "Ollama Not Running", systemImage: "pause.circle.fill", tint: .orange)
                            Spacer()
                            Button("Check Again") {
                                Task { await refreshOllamaStatus() }
                            }
                            .controlSize(.small)
                        }
                        Text("Start the Ollama app, or click Continue now and finish setup later in Settings → OCR.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                case .ollamaNotInstalled:
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            StatusBadgePill(title: "Ollama Not Installed", systemImage: "exclamationmark.triangle.fill", tint: .orange)
                            Spacer()
                            Button("Download Ollama…") {
                                model.openOllamaDownloadPage()
                            }
                            .controlSize(.small)
                            Button("Check Again") {
                                Task { await refreshOllamaStatus() }
                            }
                            .controlSize(.small)
                        }
                        Text("Install Ollama from ollama.com, or click Continue and configure OCR later in Settings → OCR.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var cloudOCRCardDetails: some View {
        let provider = wizardState.selectedCloudProvider
        let keyBinding = cloudKeyBinding(for: provider)

        VStack(alignment: .leading, spacing: 10) {
            SettingsHairline(leadingInset: 12)

            HStack(spacing: 10) {
                Text("Provider")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)

                Picker(
                    "",
                    selection: Binding(
                        get: { wizardState.selectedCloudProvider },
                        set: { newProvider in
                            wizardState.selectedCloudProvider = newProvider
                            model.selectedOCRProvider = newProvider
                            model.commitAutoSave()
                        }
                    )
                ) {
                    Text("Google Gemini").tag(OCRProvider.gemini)
                    Text("Anthropic Claude").tag(OCRProvider.claude)
                    Text("OpenAI").tag(OCRProvider.openai)
                    Text("Mistral").tag(OCRProvider.mistral)
                }
                .labelsHidden()
                .frame(width: 200)

                Spacer()
            }

            HStack(spacing: 8) {
                Group {
                    if wizardState.showCloudKeyPlaintext {
                        TextField(provider.apiKeyFieldLabel, text: keyBinding)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5, design: .monospaced))
                    } else {
                        SecureField(provider.apiKeyFieldLabel, text: keyBinding)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5))
                    }
                }

                Button {
                    wizardState.showCloudKeyPlaintext.toggle()
                } label: {
                    Image(systemName: wizardState.showCloudKeyPlaintext ? "eye.slash" : "eye")
                        .font(.system(size: 12.5))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)

                if provider == .mistral {
                    Button("Get Key…") {
                        model.openMistralApiKeyPage()
                    }
                    .controlSize(.small)
                } else {
                    Button("Test") {
                        model.selectedOCRProvider = provider
                        Task { await model.testCloudProviderConnection() }
                    }
                    .controlSize(.small)
                    .disabled(model.isTestingCloudConnection)
                }
            }

            if !model.cloudConnectionTestMessage.isEmpty && provider != .mistral {
                Text(model.cloudConnectionTestMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(model.cloudConnectionTestSucceeded == true ? Color.green : Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private func cloudKeyBinding(for provider: OCRProvider) -> Binding<String> {
        switch provider {
        case .gemini: return $model.geminiApiKey
        case .claude: return $model.anthropicApiKey
        case .openai: return $model.openaiApiKey
        case .mistral, .localOllama, .hybridMarkerOlmocr, .none: return $model.mistralApiKey
        }
    }

    private func selectOCRCategory(_ category: WizardOCRCategory) {
        wizardState.ocrCategory = category
        switch category {
        case .localOllama:
            if model.selectedOCRProvider != .localOllama && model.selectedOCRProvider != .hybridMarkerOlmocr {
                model.selectedOCRProvider = .localOllama
                if model.localOllamaModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    model.localOllamaModel = recommendedOllamaTag
                }
                model.commitAutoSave()
            }
            Task { await refreshOllamaStatus() }
        case .cloud:
            model.selectedOCRProvider = wizardState.selectedCloudProvider
            model.commitAutoSave()
        case .pdfOnly:
            model.selectedOCRProvider = .none
            model.commitAutoSave()
        }
    }

    private func refreshOllamaStatus() async {
        wizardState.isCheckingOllama = true
        let result = await model.fetchInstalledOllamaModels()
        wizardState.ollamaCheckResult = result
        wizardState.isCheckingOllama = false
    }

    // MARK: - Step 4: All Set

    private var allSetStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("You're Ready to Sync")
                    .font(.system(size: 20, weight: .bold))
                Text("Here is a summary of your configuration. You can adjust any setting anytime.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

            SettingsGroup {
                summaryRow(
                    title: "Local PDF Converter",
                    detail: toolIsValid ? PathDisplayHelper.abbreviatedPath(model.supernoteToolPath) : "Not configured yet (can be set in Settings → General)",
                    isReady: toolIsValid
                )
                SettingsHairline(leadingInset: 14)
                summaryRow(
                    title: "Obsidian Vault & Folders",
                    detail: model.notebooks.isEmpty
                        ? "No folders added yet (can be added in Settings → Folders)"
                        : "\(model.notebooks.count) folder(s) → \(model.vaultDir.isEmpty ? "Custom vault paths" : PathDisplayHelper.abbreviatedPath(model.vaultDir))",
                    isReady: model.isSetupStepComplete(.obsidianVault) && !model.notebooks.isEmpty
                )
                SettingsHairline(leadingInset: 14)
                summaryRow(
                    title: "OCR Mode",
                    detail: model.selectedOCRProvider.displayName,
                    isReady: model.isSetupStepComplete(.ocrProvider)
                )
            }

            SettingsGroup {
                HStack(spacing: 12) {
                    Image(systemName: "long.text.page.and.pencil")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 26)

                    Text("Supsidian stays available in your macOS menu bar. Click the menu bar icon to inspect changed notes and start a sync.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)

                SettingsHairline(leadingInset: 14)

                SettingsGroupRow(
                    "Open Supsidian at Login",
                    subtitle: "Launch automatically in the menu bar when signing in"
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
        }
    }

    private func summaryRow(title: String, detail: String, isReady: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: isReady ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(isReady ? .green : .orange)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Footer

    private var canContinueCurrentStep: Bool {
        switch wizardState.currentStep {
        case .welcome:
            return true
        case .converter:
            return toolIsValid
        case .folders:
            return true
        case .ocr:
            if wizardState.ocrCategory == .cloud {
                return !model.resolvedCloudApiKey(for: wizardState.selectedCloudProvider).isEmpty
                    || (wizardState.selectedCloudProvider == .mistral && !model.mistralApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            return true
        case .allSet:
            return true
        }
    }

    private var wizardFooter: some View {
        HStack(spacing: 10) {
            if wizardState.currentStep != .welcome {
                Button("Back") {
                    goBack()
                }
                .controlSize(.large)
            }

            Spacer()

            if wizardState.currentStep == .converter && !toolIsValid {
                Button("Skip for Now") {
                    goForward()
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }

            if wizardState.currentStep == .ocr && wizardState.ocrCategory == .cloud && !canContinueCurrentStep {
                Button("Skip for Now") {
                    goForward()
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }

            Button(primaryButtonTitle) {
                if wizardState.currentStep == .allSet {
                    onFinish()
                } else {
                    goForward()
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!canContinueCurrentStep)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    private var primaryButtonTitle: String {
        switch wizardState.currentStep {
        case .welcome: return "Get Started"
        case .converter, .folders, .ocr: return "Continue"
        case .allSet: return "Finish"
        }
    }

    private func goBack() {
        guard let prev = OnboardingWizardStep(rawValue: wizardState.currentStep.rawValue - 1) else {
            return
        }
        wizardState.currentStep = prev
    }

    private func goForward() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        if wizardState.currentStep == .folders {
            commitDraftFolderIfNeeded()
        } else {
            model.save(showFeedback: false)
        }
        guard let next = OnboardingWizardStep(rawValue: wizardState.currentStep.rawValue + 1) else {
            return
        }
        wizardState.currentStep = next
    }
}
