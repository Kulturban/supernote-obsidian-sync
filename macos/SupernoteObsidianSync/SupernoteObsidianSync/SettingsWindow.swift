import SwiftUI
import ServiceManagement
import AppKit
import Combine
import UniformTypeIdentifiers

extension Notification.Name {
    static let supsidianSettingsDidChange = Notification.Name("supsidianSettingsDidChange")
}

// MARK: - Models

struct NotebookConfig: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var source_dir: String
    var obsidian_note_folder: String
    var attachment_folder: String
    var state_file: String

    enum CodingKeys: String, CodingKey {
        case name
        case source_dir
        case obsidian_note_folder
        case attachment_folder
        case state_file
    }

    init(
        name: String,
        source_dir: String,
        obsidian_note_folder: String,
        attachment_folder: String,
        state_file: String
    ) {
        self.name = name
        self.source_dir = source_dir
        self.obsidian_note_folder = obsidian_note_folder
        self.attachment_folder = attachment_folder
        self.state_file = state_file
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        self.id = UUID()
        self.name = try container.decode(String.self, forKey: .name)
        self.source_dir = try container.decode(String.self, forKey: .source_dir)
        self.obsidian_note_folder = try container.decode(String.self, forKey: .obsidian_note_folder)
        self.attachment_folder = try container.decode(String.self, forKey: .attachment_folder)
        self.state_file = try container.decode(String.self, forKey: .state_file)
    }
}

struct CustomOCRInstructionItem: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var enabled: Bool
    var instruction: String

    static let exampleMeetingActionItems = CustomOCRInstructionItem(
        id: "example-meeting-action-items",
        name: "Meeting & Action Items",
        enabled: false,
        instruction: "Organize handwritten meeting notes into clean sections (topics, key decisions, and follow-ups). Convert clearly marked to-dos, checkboxes, or explicit action items into Markdown task items ('- [ ] ...') while keeping owner names and dates intact. Do not invent tasks or change factual content."
    )

    static let exampleStudyLectureNotes = CustomOCRInstructionItem(
        id: "example-study-lecture-notes",
        name: "Study & Lecture Notes",
        enabled: false,
        instruction: "Structure lecture and study notes clearly with concise bullet lists and sub-bullets. Highlight explicit definitions and key terms in **bold**, and preserve technical terms, formulas, symbols, and original language terminology verbatim."
    )

    static let exampleLightCleanup = CustomOCRInstructionItem(
        id: "example-light-cleanup",
        name: "Light Cleanup",
        enabled: false,
        instruction: "Fix only obvious handwriting spelling mistakes, broken word wraps, and unambiguous abbreviations so the Markdown reads cleanly. Preserve the original language, meaning, structure, and tone without adding explanations or new content."
    )

    static let defaultExamplePrompts: [CustomOCRInstructionItem] = [
        .exampleMeetingActionItems,
        .exampleStudyLectureNotes,
        .exampleLightCleanup,
    ]

    init(
        id: String = UUID().uuidString,
        name: String,
        enabled: Bool = true,
        instruction: String
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.instruction = instruction
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case enabled
        case instruction
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? "Custom Instruction"
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.instruction = try container.decodeIfPresent(String.self, forKey: .instruction) ?? ""
    }
}

struct CloudModelPreset: Identifiable, Hashable {
    let modelId: String
    let label: String

    var id: String { modelId }
}

enum OCRReasoningEffort: String, CaseIterable, Identifiable {
    case minimal
    case low
    case medium
    case high

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .minimal:
            return "Minimal (fewer tokens)"
        case .low:
            return "Low (Recommended)"
        case .medium:
            return "Medium"
        case .high:
            return "High"
        }
    }

    static func normalized(from rawValue: String) -> OCRReasoningEffort {
        let cleaned = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return OCRReasoningEffort(rawValue: cleaned) ?? .low
    }
}

enum AnnotatedPDFPagesMode: String, CaseIterable, Identifiable {
    case annotatedOnly = "annotated_only"
    case allPages = "all_pages"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .annotatedOnly:
            return "Only annotated pages"
        case .allPages:
            return "All pages"
        }
    }

    static func normalized(from rawValue: String) -> AnnotatedPDFPagesMode {
        let cleaned = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ["all", "all_pages"].contains(cleaned) {
            return .allPages
        }
        return .annotatedOnly
    }
}

enum AnnotatedPDFColorMode: String, CaseIterable, Identifiable {
    case color = "color"
    case bw = "bw"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .color:
            return "Color"
        case .bw:
            return "Black & White"
        }
    }

    static func normalized(from rawValue: String) -> AnnotatedPDFColorMode {
        let cleaned = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ["bw", "grayscale", "black_and_white", "monochrome", "sw"].contains(cleaned) {
            return .bw
        }
        return .color
    }
}

enum OCRProvider: String, CaseIterable, Identifiable {
    case mistral
    case gemini
    case claude
    case openai
    case localOllama = "local_ollama"
    case hybridMarkerOlmocr = "hybrid_marker_olmocr"
    case none = "none"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .mistral:
            return "Mistral"
        case .gemini:
            return "Google Gemini"
        case .claude:
            return "Anthropic Claude"
        case .openai:
            return "OpenAI"
        case .localOllama:
            return "Local Ollama (Manual Layout)"
        case .hybridMarkerOlmocr:
            return "Local Ollama + Marker (Auto Layout · Experimental)"
        case .none:
            return "No OCR (PDF Embed Only)"
        }
    }

    var providerDescription: String? {
        switch self {
        case .localOllama:
            return "Define image crops, ignored areas, and H1–H4 headings manually in Sync Edit Studio."
        case .hybridMarkerOlmocr:
            return "Automatically detects sketches via Marker (experimental); manual Sync Edit regions also supported."
        default:
            return nil
        }
    }

    var isCloudVLM: Bool {
        switch self {
        case .gemini, .claude, .openai:
            return true
        case .mistral, .localOllama, .hybridMarkerOlmocr, .none:
            return false
        }
    }

    var defaultCloudModel: String {
        switch self {
        case .gemini:
            return "gemini-4-hydrogen"
        case .claude:
            return "claude-sonnet-5-5"
        case .openai:
            return "gpt-6.1-terra"
        case .mistral, .localOllama, .hybridMarkerOlmocr, .none:
            return ""
        }
    }

    var cloudModelPresets: [CloudModelPreset] {
        switch self {
        case .gemini:
            return [
                CloudModelPreset(modelId: "gemini-3.5-flash-lite", label: "Fast & low cost"),
                CloudModelPreset(modelId: "gemini-3.8-flash", label: "Fast successor to 2.5 Pro"),
                CloudModelPreset(modelId: "gemini-4-hydrogen", label: "Recommended — fast & balanced"),
                CloudModelPreset(modelId: "gemini-4-neon", label: "High precision (handwriting & sketches)"),
                CloudModelPreset(modelId: "gemini-4-argon", label: "Efficient frontier reasoning"),
                CloudModelPreset(modelId: "gemini-4-carbon", label: "Maximum — visually complex pages"),
            ]
        case .claude:
            return [
                CloudModelPreset(modelId: "claude-haiku-5-5", label: "Fast & low cost"),
                CloudModelPreset(modelId: "claude-sonnet-5-5", label: "Recommended — balanced"),
                CloudModelPreset(modelId: "claude-opus-5-5", label: "High precision"),
                CloudModelPreset(modelId: "claude-fable-5-2", label: "Maximum"),
            ]
        case .openai:
            return [
                CloudModelPreset(modelId: "gpt-6-luna", label: "Fast & low cost"),
                CloudModelPreset(modelId: "gpt-6.1-terra", label: "Recommended — visual reasoning & coordinates"),
                CloudModelPreset(modelId: "gpt-6.2-sol", label: "Balanced flagship"),
                CloudModelPreset(modelId: "gpt-6.2-astra", label: "Maximum"),
            ]
        case .mistral, .localOllama, .hybridMarkerOlmocr, .none:
            return []
        }
    }

    var supportsCustomPromptInstructions: Bool {
        switch self {
        case .localOllama, .hybridMarkerOlmocr, .gemini, .claude, .openai:
            return true
        case .mistral, .none:
            return false
        }
    }

    var supportsSyncEditRegions: Bool {
        switch self {
        case .localOllama, .hybridMarkerOlmocr, .gemini, .claude, .openai:
            return true
        case .mistral, .none:
            return false
        }
    }

    var supportsHashTaskConversion: Bool {
        self != .none
    }

    var capabilityTags: [(title: String, icon: String)] {
        switch self {
        case .localOllama:
            return [
                ("On-Device · Private", "lock.shield"),
                ("Page Cache", "internaldrive"),
                ("Blank-Page Filter", "doc.viewfinder"),
                ("Custom Prompts", "text.bubble"),
                ("Sync Edit Regions", "crop")
            ]
        case .hybridMarkerOlmocr:
            return [
                ("On-Device · Private", "lock.shield"),
                ("Page Cache", "internaldrive"),
                ("Blank-Page Filter", "doc.viewfinder"),
                ("Auto Sketch Crop", "photo.on.rectangle"),
                ("Custom Prompts", "text.bubble"),
                ("Sync Edit Regions", "crop")
            ]
        case .gemini, .claude, .openai:
            return [
                ("Cloud · API Key", "cloud"),
                ("Page Cache", "internaldrive"),
                ("Blank-Page Filter", "doc.viewfinder"),
                ("Auto Sketch Crop", "photo.on.rectangle"),
                ("Custom Prompts", "text.bubble"),
                ("Sync Edit Regions", "crop")
            ]
        case .mistral:
            return [
                ("Cloud · API Key", "cloud"),
                ("Full-PDF OCR", "doc.richtext"),
                ("Auto Sketch Crop", "photo.on.rectangle")
            ]
        case .none:
            return [
                ("On-Device · No OCR", "lock.shield"),
                ("PDF Embed Only", "doc.richtext"),
                ("No API Key", "checkmark.circle")
            ]
        }
    }

    var suggestedCloudModels: [String] {
        cloudModelPresets.map(\.modelId)
    }

    var apiKeyEnvVarName: String {
        switch self {
        case .mistral:
            return "MISTRAL_API_KEY"
        case .gemini:
            return "GEMINI_API_KEY"
        case .claude:
            return "ANTHROPIC_API_KEY"
        case .openai:
            return "OPENAI_API_KEY"
        case .localOllama, .hybridMarkerOlmocr, .none:
            return ""
        }
    }

    var apiKeyFieldLabel: String {
        switch self {
        case .mistral:
            return "Mistral API key"
        case .gemini:
            return "Gemini API key"
        case .claude:
            return "Anthropic API key"
        case .openai:
            return "OpenAI API key"
        case .localOllama, .hybridMarkerOlmocr, .none:
            return "API key"
        }
    }

    static func normalized(from rawValue: String) -> OCRProvider {
        let cleaned = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ["none", "disabled", "no_ocr", "off", "pdf_only"].contains(cleaned) {
            return .none
        }
        return OCRProvider(rawValue: cleaned) ?? .mistral
    }
}

struct SyncConfig: Codable {
    var vault_dir: String
    var supernote_tool_path: String
    var check_interval_seconds: Int
    var file_stability_wait_seconds: Int
    var task_marker: String
    var task_tag: String
    var custom_ocr_instruction: String?
    var custom_ocr_instructions: [CustomOCRInstructionItem]?
    var open_requires_obsidian_running: Bool
    var open_supernote_partner_before_sync: Bool
    var supernote_partner_app: String
    var supernote_partner_sync_delay_seconds: Int
    var ocr_provider: String
    var ocr_model: String
    var ocr_reasoning_effort: String
    var gemini_api_key: String
    var anthropic_api_key: String
    var openai_api_key: String
    var local_ollama_url: String
    var local_ollama_model: String
    var local_ollama_fallback_model: String
    var local_ollama_num_ctx: Int
    var local_ollama_unload_after_note: Bool
    var hybrid_marker_command: String
    var annotated_pdf_pages_mode: String
    var annotated_pdf_color_mode: String
    var notebooks: [NotebookConfig]

    static let `default` = SyncConfig(
        vault_dir: "",
        supernote_tool_path: "",
        check_interval_seconds: 60,
        file_stability_wait_seconds: 10,
        task_marker: "#",
        task_tag: "#task",
        custom_ocr_instruction: "",
        custom_ocr_instructions: CustomOCRInstructionItem.defaultExamplePrompts,
        open_requires_obsidian_running: true,
        open_supernote_partner_before_sync: false,
        supernote_partner_app: "Supernote Partner",
        supernote_partner_sync_delay_seconds: 15,
        ocr_provider: OCRProvider.localOllama.rawValue,
        ocr_model: "",
        ocr_reasoning_effort: OCRReasoningEffort.low.rawValue,
        gemini_api_key: "",
        anthropic_api_key: "",
        openai_api_key: "",
        local_ollama_url: "http://localhost:11434/api/generate",
        local_ollama_model: "qwen3.5:9b",
        local_ollama_fallback_model: "",
        local_ollama_num_ctx: 16384,
        local_ollama_unload_after_note: true,
        hybrid_marker_command: "marker_single",
        annotated_pdf_pages_mode: AnnotatedPDFPagesMode.annotatedOnly.rawValue,
        annotated_pdf_color_mode: AnnotatedPDFColorMode.color.rawValue,
        notebooks: []
    )

    enum CodingKeys: String, CodingKey {
        case vault_dir
        case supernote_tool_path
        case check_interval_seconds
        case file_stability_wait_seconds
        case task_marker
        case task_tag
        case custom_ocr_instruction
        case custom_ocr_instructions
        case open_requires_obsidian_running
        case open_supernote_partner_before_sync
        case supernote_partner_app
        case supernote_partner_sync_delay_seconds
        case ocr_provider
        case ocr_model
        case ocr_reasoning_effort
        case gemini_api_key
        case anthropic_api_key
        case openai_api_key
        case local_ollama_url
        case local_ollama_model
        case local_ollama_fallback_model
        case local_ollama_num_ctx
        case local_ollama_unload_after_note
        case hybrid_marker_command
        case annotated_pdf_pages_mode
        case annotated_pdf_color_mode
        case notebooks
    }

    init(
        vault_dir: String,
        supernote_tool_path: String,
        check_interval_seconds: Int,
        file_stability_wait_seconds: Int,
        task_marker: String,
        task_tag: String,
        custom_ocr_instruction: String?,
        custom_ocr_instructions: [CustomOCRInstructionItem]? = nil,
        open_requires_obsidian_running: Bool,
        open_supernote_partner_before_sync: Bool,
        supernote_partner_app: String,
        supernote_partner_sync_delay_seconds: Int,
        ocr_provider: String,
        ocr_model: String = "",
        ocr_reasoning_effort: String = OCRReasoningEffort.low.rawValue,
        gemini_api_key: String = "",
        anthropic_api_key: String = "",
        openai_api_key: String = "",
        local_ollama_url: String,
        local_ollama_model: String,
        local_ollama_fallback_model: String = "",
        local_ollama_num_ctx: Int,
        local_ollama_unload_after_note: Bool,
        hybrid_marker_command: String,
        annotated_pdf_pages_mode: String = AnnotatedPDFPagesMode.annotatedOnly.rawValue,
        annotated_pdf_color_mode: String = AnnotatedPDFColorMode.color.rawValue,
        notebooks: [NotebookConfig]
    ) {
        self.vault_dir = vault_dir
        self.supernote_tool_path = supernote_tool_path
        self.check_interval_seconds = check_interval_seconds
        self.file_stability_wait_seconds = file_stability_wait_seconds
        self.task_marker = task_marker
        self.task_tag = task_tag
        self.custom_ocr_instruction = custom_ocr_instruction
        self.custom_ocr_instructions = custom_ocr_instructions
        self.open_requires_obsidian_running = open_requires_obsidian_running
        self.open_supernote_partner_before_sync = open_supernote_partner_before_sync
        self.supernote_partner_app = supernote_partner_app
        self.supernote_partner_sync_delay_seconds = supernote_partner_sync_delay_seconds
        self.ocr_provider = ocr_provider
        self.ocr_model = ocr_model
        self.ocr_reasoning_effort = ocr_reasoning_effort
        self.gemini_api_key = gemini_api_key
        self.anthropic_api_key = anthropic_api_key
        self.openai_api_key = openai_api_key
        self.local_ollama_url = local_ollama_url
        self.local_ollama_model = local_ollama_model
        self.local_ollama_fallback_model = local_ollama_fallback_model
        self.local_ollama_num_ctx = local_ollama_num_ctx
        self.local_ollama_unload_after_note = local_ollama_unload_after_note
        self.hybrid_marker_command = hybrid_marker_command
        self.annotated_pdf_pages_mode = annotated_pdf_pages_mode
        self.annotated_pdf_color_mode = annotated_pdf_color_mode
        self.notebooks = notebooks
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        self.vault_dir = try container.decodeIfPresent(String.self, forKey: .vault_dir) ?? ""
        self.supernote_tool_path = try container.decodeIfPresent(String.self, forKey: .supernote_tool_path) ?? ""
        self.check_interval_seconds = try container.decodeIfPresent(Int.self, forKey: .check_interval_seconds) ?? 60
        self.file_stability_wait_seconds = try container.decodeIfPresent(Int.self, forKey: .file_stability_wait_seconds) ?? 10
        self.task_marker = try container.decodeIfPresent(String.self, forKey: .task_marker) ?? "#"
        self.task_tag = try container.decodeIfPresent(String.self, forKey: .task_tag) ?? "#task"
        self.custom_ocr_instruction = try container.decodeIfPresent(String.self, forKey: .custom_ocr_instruction)
        self.custom_ocr_instructions = try container.decodeIfPresent([CustomOCRInstructionItem].self, forKey: .custom_ocr_instructions)
        self.open_requires_obsidian_running = try container.decodeIfPresent(Bool.self, forKey: .open_requires_obsidian_running) ?? true
        self.open_supernote_partner_before_sync = try container.decodeIfPresent(Bool.self, forKey: .open_supernote_partner_before_sync) ?? false
        self.supernote_partner_app = try container.decodeIfPresent(String.self, forKey: .supernote_partner_app) ?? "Supernote Partner"
        self.supernote_partner_sync_delay_seconds = try container.decodeIfPresent(Int.self, forKey: .supernote_partner_sync_delay_seconds) ?? 15
        self.ocr_provider = try container.decodeIfPresent(String.self, forKey: .ocr_provider) ?? OCRProvider.mistral.rawValue
        self.ocr_model = try container.decodeIfPresent(String.self, forKey: .ocr_model) ?? ""
        self.ocr_reasoning_effort = OCRReasoningEffort.normalized(
            from: try container.decodeIfPresent(String.self, forKey: .ocr_reasoning_effort) ?? OCRReasoningEffort.low.rawValue
        ).rawValue
        self.gemini_api_key = try container.decodeIfPresent(String.self, forKey: .gemini_api_key) ?? ""
        self.anthropic_api_key = try container.decodeIfPresent(String.self, forKey: .anthropic_api_key) ?? ""
        self.openai_api_key = try container.decodeIfPresent(String.self, forKey: .openai_api_key) ?? ""
        self.local_ollama_url = try container.decodeIfPresent(String.self, forKey: .local_ollama_url) ?? "http://localhost:11434/api/generate"
        self.local_ollama_model = try container.decodeIfPresent(String.self, forKey: .local_ollama_model) ?? "qwen3.5:9b"
        self.local_ollama_fallback_model = try container.decodeIfPresent(String.self, forKey: .local_ollama_fallback_model) ?? ""
        self.local_ollama_num_ctx = try container.decodeIfPresent(Int.self, forKey: .local_ollama_num_ctx) ?? 16384
        self.local_ollama_unload_after_note = try container.decodeIfPresent(Bool.self, forKey: .local_ollama_unload_after_note) ?? true
        self.hybrid_marker_command = try container.decodeIfPresent(String.self, forKey: .hybrid_marker_command) ?? "marker_single"
        self.annotated_pdf_pages_mode = AnnotatedPDFPagesMode.normalized(
            from: try container.decodeIfPresent(String.self, forKey: .annotated_pdf_pages_mode) ?? AnnotatedPDFPagesMode.annotatedOnly.rawValue
        ).rawValue
        self.annotated_pdf_color_mode = AnnotatedPDFColorMode.normalized(
            from: try container.decodeIfPresent(String.self, forKey: .annotated_pdf_color_mode) ?? AnnotatedPDFColorMode.color.rawValue
        ).rawValue
        self.notebooks = try container.decodeIfPresent([NotebookConfig].self, forKey: .notebooks) ?? []
    }
}

enum SettingsSection: String, CaseIterable, Identifiable {
    case setup = "Setup"
    case obsidianSettings = "Obsidian Settings"
    case folders = "Folders"
    case ocrTasks = "OCR"
    case advanced = "Advanced"
    case diagnostics = "About & Diagnostics"

    var id: String { rawValue }

    var displayTitle: String {
        switch self {
        case .setup:
            return "Setup"
        case .obsidianSettings:
            return "General"
        case .folders:
            return "Folders"
        case .ocrTasks:
            return "OCR"
        case .advanced:
            return "Advanced"
        case .diagnostics:
            return "About & Diagnostics"
        }
    }

    var icon: String {
        switch self {
        case .setup:
            return "checkmark.seal.fill"
        case .obsidianSettings:
            return "gearshape.fill"
        case .folders:
            return "folder.fill"
        case .ocrTasks:
            return "text.viewfinder"
        case .advanced:
            return "slider.horizontal.3"
        case .diagnostics:
            return "stethoscope"
        }
    }

    var badgeColor: Color {
        switch self {
        case .setup:
            return .accentColor
        case .obsidianSettings:
            return .gray
        case .folders:
            return .blue
        case .ocrTasks:
            return .purple
        case .advanced:
            return .orange
        case .diagnostics:
            return .teal
        }
    }

    var subtitle: String {
        switch self {
        case .setup:
            return "Required first-time configuration"
        case .obsidianSettings:
            return "Vault location, login startup, and converter binary"
        case .folders:
            return "Supernote to Obsidian folder mappings"
        case .ocrTasks:
            return "Provider, models, custom instructions, and annotated PDFs"
        case .advanced:
            return "Sync timing and companion app behavior"
        case .diagnostics:
            return "Version info, system checks, and logs"
        }
    }
}

enum SetupStep: String, CaseIterable, Identifiable {
    case obsidianVault
    case supernoteTool
    case ocrProvider
    case folders

    var id: String { rawValue }

    var number: Int {
        switch self {
        case .obsidianVault:
            return 1
        case .supernoteTool:
            return 2
        case .ocrProvider:
            return 3
        case .folders:
            return 4
        }
    }

    var title: String {
        switch self {
        case .obsidianVault:
            return "Choose your Obsidian vault"
        case .supernoteTool:
            return "Connect supernote-tool"
        case .ocrProvider:
            return "Choose OCR provider"
        case .folders:
            return "Add a Supernote folder"
        }
    }

    var description: String {
        switch self {
        case .obsidianVault:
            return "The app needs your Obsidian vault so it knows where to save Markdown files and attachments."
        case .supernoteTool:
            return "supernote-tool converts Supernote .note files into PDFs before they are sent to OCR."
        case .ocrProvider:
            return "Choose how Supsidian should turn handwriting into searchable Markdown text."
        case .folders:
            return "Choose which Supernote folders should sync, and where they should appear in Obsidian."
        }
    }

    var buttonTitle: String {
        switch self {
        case .obsidianVault, .supernoteTool:
            return "Open General"
        case .ocrProvider:
            return "Open OCR"
        case .folders:
            return "Open Folders"
        }
    }

    var targetSection: SettingsSection {
        switch self {
        case .obsidianVault, .supernoteTool:
            return .obsidianSettings
        case .ocrProvider:
            return .ocrTasks
        case .folders:
            return .folders
        }
    }

    var icon: String {
        switch self {
        case .obsidianVault:
            return "square.stack.3d.up"
        case .supernoteTool:
            return "wrench.and.screwdriver"
        case .ocrProvider:
            return "text.viewfinder"
        case .folders:
            return "folder.badge.plus"
        }
    }
}

// MARK: - View Model

// MARK: - View Model

@MainActor
final class SettingsViewModel: ObservableObject {
    var savedSettingsExist: Bool {
        let configURL = FileManager.default
            .homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Supernote Obsidian Sync/config.json")

        return FileManager.default.fileExists(atPath: configURL.path)
    }

    @Published var vaultDir = ""
    @Published var supernoteToolPath = ""
    @Published var checkIntervalSeconds = "60"
    @Published var fileStabilityWaitSeconds = "10"
    @Published var taskMarker = "#"
    @Published var taskTag = "#task"
    @Published var customOcrInstruction = ""
    @Published var customOCRInstructions: [CustomOCRInstructionItem] = CustomOCRInstructionItem.defaultExamplePrompts
    @Published var selectedInstructionID: String? = CustomOCRInstructionItem.defaultExamplePrompts.first?.id
    @Published var openRequiresObsidianRunning = true
    @Published var openSupernotePartnerBeforeSync = false
    @Published var supernotePartnerApp = "Supernote Partner"
    @Published var supernotePartnerSyncDelaySeconds = "15"
    @Published var ocrProvider = OCRProvider.localOllama.rawValue
    @Published var ocrModel = ""
    @Published var ocrReasoningEffort = OCRReasoningEffort.low.rawValue
    @Published var geminiApiKey = ""
    @Published var anthropicApiKey = ""
    @Published var openaiApiKey = ""
    @Published var showCloudApiKey = false
    @Published var isTestingCloudConnection = false
    @Published var cloudConnectionTestMessage = ""
    @Published var cloudConnectionTestSucceeded: Bool? = nil
    @Published var isLoadingAvailableModels = false
    @Published var availableCloudModels: [String] = []
    @Published var loadAvailableModelsMessage = ""
    @Published var loadAvailableModelsSucceeded: Bool? = nil
    @Published var localOllamaURL = "http://localhost:11434/api/generate"
    @Published var localOllamaModel = "qwen3.5:9b"
    @Published var localOllamaFallbackModel = ""
    @Published var localOllamaNumCtx = "16384"
    @Published var localOllamaUnloadAfterNote = true
    @Published var hybridMarkerCommand = "marker_single"
    @Published var annotatedPDFPagesMode = AnnotatedPDFPagesMode.annotatedOnly.rawValue
    @Published var annotatedPDFColorMode = AnnotatedPDFColorMode.color.rawValue
    @Published var mistralApiKey = ""
    @Published var notebooks: [NotebookConfig] = []
    @Published var selectedNotebookID: UUID? = nil
    @Published var statusMessage = ""
    @Published var statusIsError = false
    @Published var saveFeedbackVisible = false
    @Published var localOCRStatusMessage = ""
    @Published var isRunningLocalOCRCommand = false
    @Published var isInstallingOllamaModel = false
    @Published var ollamaInstallProgress: Double? = nil
    @Published var startAtLoginEnabled = false
    @Published var selectedSection: SettingsSection = .obsidianSettings
    @Published private(set) var lastSavedFormSnapshot: String = ""

    private let appSupportDir: URL
    private let configURL: URL
    private let envURL: URL
    private var lastLoadedConfigSignature: String = ""
    private var wasSetupReadyOnLastSave = false
    private var saveFeedbackTask: Task<Void, Never>?

    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library")
            .appendingPathComponent("LaunchAgents")
            .appendingPathComponent("com.kulturban.supsidian.login.plist")
    }

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser

        self.appSupportDir = home
            .appendingPathComponent("Library")
            .appendingPathComponent("Application Support")
            .appendingPathComponent("Supernote Obsidian Sync")

        self.configURL = appSupportDir.appendingPathComponent("config.json")
        self.envURL = appSupportDir.appendingPathComponent(".env")

        load()
    }

    // MARK: Load / Save

    private func currentFilesSignature() -> String {
        func statPart(_ url: URL) -> String {
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else {
                return "missing"
            }
            let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            return "\(mtime):\(size)"
        }
        return "\(statPart(configURL))|\(statPart(envURL))"
    }

    func reloadIfChanged() {
        let sig = currentFilesSignature()
        guard sig != lastLoadedConfigSignature else {
            return
        }
        load()
    }

    func load() {
        do {
            try FileManager.default.createDirectory(
                at: appSupportDir,
                withIntermediateDirectories: true
            )

            let config: SyncConfig

            if FileManager.default.fileExists(atPath: configURL.path) {
                let data = try Data(contentsOf: configURL)
                config = try JSONDecoder().decode(SyncConfig.self, from: data)
            } else {
                config = .default
            }

            apply(config)
            mistralApiKey = loadEnvValue(for: "MISTRAL_API_KEY") ?? ""
            refreshStartAtLoginStatus()
            lastLoadedConfigSignature = currentFilesSignature()
            lastSavedFormSnapshot = currentFormSnapshot
            wasSetupReadyOnLastSave = setupReady
            if selectedSection == .setup {
                selectedSection = .obsidianSettings
            }
            statusIsError = false
            statusMessage = "Settings loaded."
        } catch {
            statusIsError = true
            statusMessage = "Failed to load settings: \(error.localizedDescription)"
        }
    }

    var currentFormSnapshot: String {
        struct Snapshot: Encodable {
            let vaultDir: String
            let supernoteToolPath: String
            let checkIntervalSeconds: String
            let fileStabilityWaitSeconds: String
            let taskMarker: String
            let taskTag: String
            let customOCRInstructions: [CustomOCRInstructionItem]
            let openRequiresObsidianRunning: Bool
            let openSupernotePartnerBeforeSync: Bool
            let supernotePartnerApp: String
            let supernotePartnerSyncDelaySeconds: String
            let ocrProvider: String
            let ocrModel: String
            let ocrReasoningEffort: String
            let geminiApiKey: String
            let anthropicApiKey: String
            let openaiApiKey: String
            let mistralApiKey: String
            let localOllamaURL: String
            let localOllamaModel: String
            let localOllamaFallbackModel: String
            let localOllamaNumCtx: String
            let localOllamaUnloadAfterNote: Bool
            let hybridMarkerCommand: String
            let annotatedPDFPagesMode: String
            let annotatedPDFColorMode: String
            let notebooks: [NotebookConfig]
        }

        let snapshot = Snapshot(
            vaultDir: vaultDir,
            supernoteToolPath: supernoteToolPath,
            checkIntervalSeconds: checkIntervalSeconds,
            fileStabilityWaitSeconds: fileStabilityWaitSeconds,
            taskMarker: taskMarker,
            taskTag: taskTag,
            customOCRInstructions: customOCRInstructions,
            openRequiresObsidianRunning: openRequiresObsidianRunning,
            openSupernotePartnerBeforeSync: openSupernotePartnerBeforeSync,
            supernotePartnerApp: supernotePartnerApp,
            supernotePartnerSyncDelaySeconds: supernotePartnerSyncDelaySeconds,
            ocrProvider: ocrProvider,
            ocrModel: ocrModel,
            ocrReasoningEffort: ocrReasoningEffort,
            geminiApiKey: geminiApiKey,
            anthropicApiKey: anthropicApiKey,
            openaiApiKey: openaiApiKey,
            mistralApiKey: mistralApiKey,
            localOllamaURL: localOllamaURL,
            localOllamaModel: localOllamaModel,
            localOllamaFallbackModel: localOllamaFallbackModel,
            localOllamaNumCtx: localOllamaNumCtx,
            localOllamaUnloadAfterNote: localOllamaUnloadAfterNote,
            hybridMarkerCommand: hybridMarkerCommand,
            annotatedPDFPagesMode: annotatedPDFPagesMode,
            annotatedPDFColorMode: annotatedPDFColorMode,
            notebooks: notebooks
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(snapshot),
              let str = String(data: data, encoding: .utf8)
        else {
            return UUID().uuidString
        }
        return str
    }

    var hasUnsavedChanges: Bool {
        !lastSavedFormSnapshot.isEmpty && currentFormSnapshot != lastSavedFormSnapshot
    }

    func commitAutoSave() {
        guard hasUnsavedChanges else { return }

        let errors = validateSettings()
        if errors.isEmpty {
            save(showFeedback: true)
        } else if !wasSetupReadyOnLastSave {
            // Persist incremental onboarding steps before initial setup is complete.
            save(showFeedback: true)
        }
    }

    func flushPendingChangesOnClose() {
        guard hasUnsavedChanges else { return }
        if validateSettings().isEmpty || !wasSetupReadyOnLastSave {
            save(showFeedback: false)
        }
    }

    func revertUnsavedChanges() {
        load()
    }

    func save(showFeedback: Bool = true) {
        do {
            try FileManager.default.createDirectory(
                at: appSupportDir,
                withIntermediateDirectories: true
            )

            let config = SyncConfig(
                vault_dir: vaultDir,
                supernote_tool_path: supernoteToolPath,
                check_interval_seconds: Int(checkIntervalSeconds) ?? 60,
                file_stability_wait_seconds: Int(fileStabilityWaitSeconds) ?? 10,
                task_marker: taskMarker,
                task_tag: taskTag,
                custom_ocr_instruction: "",
                custom_ocr_instructions: customOCRInstructions,
                open_requires_obsidian_running: openRequiresObsidianRunning,
                open_supernote_partner_before_sync: openSupernotePartnerBeforeSync,
                supernote_partner_app: supernotePartnerApp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Supernote Partner"
                    : supernotePartnerApp.trimmingCharacters(in: .whitespacesAndNewlines),
                supernote_partner_sync_delay_seconds: parsedSupernotePartnerSyncDelaySeconds ?? 15,
                ocr_provider: selectedOCRProvider.rawValue,
                ocr_model: ocrModel.trimmingCharacters(in: .whitespacesAndNewlines),
                ocr_reasoning_effort: selectedOCRReasoningEffort.rawValue,
                gemini_api_key: geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                anthropic_api_key: anthropicApiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                openai_api_key: openaiApiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                local_ollama_url: localOllamaURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "http://localhost:11434/api/generate"
                    : localOllamaURL.trimmingCharacters(in: .whitespacesAndNewlines),
                local_ollama_model: localOllamaModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "qwen3.5:9b"
                    : localOllamaModel.trimmingCharacters(in: .whitespacesAndNewlines),
                local_ollama_fallback_model: localOllamaFallbackModel.trimmingCharacters(in: .whitespacesAndNewlines),
                local_ollama_num_ctx: parsedLocalOllamaNumCtx ?? 16384,
                local_ollama_unload_after_note: localOllamaUnloadAfterNote,
                hybrid_marker_command: hybridMarkerCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "marker_single"
                    : hybridMarkerCommand.trimmingCharacters(in: .whitespacesAndNewlines),
                annotated_pdf_pages_mode: selectedAnnotatedPDFPagesMode.rawValue,
                annotated_pdf_color_mode: selectedAnnotatedPDFColorMode.rawValue,
                notebooks: notebooks
            )

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

            let data = try encoder.encode(config)
            try data.write(to: configURL, options: [.atomic])
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: configURL.path
            )

            let trimmedMistralKey = mistralApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if selectedOCRProvider == .mistral || !trimmedMistralKey.isEmpty {
                let envText = "MISTRAL_API_KEY=\(trimmedMistralKey)\n"
                try envText.write(to: envURL, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes(
                    [.posixPermissions: 0o600],
                    ofItemAtPath: envURL.path
                )
            }

            lastLoadedConfigSignature = currentFilesSignature()
            lastSavedFormSnapshot = currentFormSnapshot
            wasSetupReadyOnLastSave = setupReady
            NotificationCenter.default.post(name: .supsidianSettingsDidChange, object: nil)
            statusIsError = false

            if showFeedback {
                triggerSaveFeedback()
            }

            if let nextStep = nextSetupStep {
                statusMessage = "Settings saved. Continue setup: \(nextStep.title)."
            } else {
                statusMessage = "Settings saved. Sync is ready."
            }
        } catch {
            statusIsError = true
            statusMessage = "Failed to save settings: \(error.localizedDescription)"
        }
    }

    private func triggerSaveFeedback() {
        saveFeedbackTask?.cancel()
        saveFeedbackVisible = true
        saveFeedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled, let self else { return }
            self.saveFeedbackVisible = false
        }
    }

    private func apply(_ config: SyncConfig) {
        vaultDir = config.vault_dir
        supernoteToolPath = config.supernote_tool_path
        checkIntervalSeconds = String(config.check_interval_seconds)
        fileStabilityWaitSeconds = String(config.file_stability_wait_seconds)
        taskMarker = config.task_marker
        taskTag = config.task_tag
        customOcrInstruction = config.custom_ocr_instruction ?? ""
        let promptMigration = CustomOCRPromptMigration.migrate(
            savedItems: config.custom_ocr_instructions,
            legacySingleInstruction: config.custom_ocr_instruction,
            id: { $0.id },
            name: { $0.name },
            instruction: { $0.instruction },
            makeDefaults: { CustomOCRInstructionItem.defaultExamplePrompts },
            makeLegacyItem: { legacyText in
                CustomOCRInstructionItem(
                    name: "Custom Instruction",
                    enabled: true,
                    instruction: legacyText
                )
            }
        )
        customOCRInstructions = promptMigration.items
        if promptMigration.didMigrateLegacyDefault && FileManager.default.fileExists(atPath: configURL.path) {
            DispatchQueue.main.async { [weak self] in
                guard let self, FileManager.default.fileExists(atPath: self.configURL.path) else {
                    return
                }
                self.save(showFeedback: false)
            }
        }
        if let currentInstructionID = selectedInstructionID,
           customOCRInstructions.contains(where: { $0.id == currentInstructionID }) {
            selectedInstructionID = currentInstructionID
        } else {
            selectedInstructionID = customOCRInstructions.first?.id
        }
        openRequiresObsidianRunning = config.open_requires_obsidian_running
        let trimmedPartnerApp = config.supernote_partner_app.trimmingCharacters(in: .whitespacesAndNewlines)
        openSupernotePartnerBeforeSync = config.open_supernote_partner_before_sync
        supernotePartnerApp = trimmedPartnerApp.isEmpty ? "Supernote Partner" : trimmedPartnerApp
        supernotePartnerSyncDelaySeconds = String(
            config.supernote_partner_sync_delay_seconds > 0
                && !UInt64(config.supernote_partner_sync_delay_seconds).multipliedReportingOverflow(by: 1_000_000_000).overflow
                ? config.supernote_partner_sync_delay_seconds
                : 15
        )
        ocrProvider = OCRProvider.normalized(from: config.ocr_provider).rawValue
        ocrModel = config.ocr_model
        ocrReasoningEffort = OCRReasoningEffort.normalized(from: config.ocr_reasoning_effort).rawValue
        geminiApiKey = config.gemini_api_key
        anthropicApiKey = config.anthropic_api_key
        openaiApiKey = config.openai_api_key
        localOllamaURL = config.local_ollama_url.isEmpty ? "http://localhost:11434/api/generate" : config.local_ollama_url
        localOllamaModel = config.local_ollama_model.isEmpty ? "qwen3.5:9b" : config.local_ollama_model
        localOllamaFallbackModel = config.local_ollama_fallback_model.trimmingCharacters(in: .whitespacesAndNewlines)
        localOllamaNumCtx = String(config.local_ollama_num_ctx > 0 ? config.local_ollama_num_ctx : 16384)
        localOllamaUnloadAfterNote = config.local_ollama_unload_after_note
        hybridMarkerCommand = config.hybrid_marker_command.isEmpty ? "marker_single" : config.hybrid_marker_command
        annotatedPDFPagesMode = AnnotatedPDFPagesMode.normalized(from: config.annotated_pdf_pages_mode).rawValue
        annotatedPDFColorMode = AnnotatedPDFColorMode.normalized(from: config.annotated_pdf_color_mode).rawValue
        let existingIDsByKey = Dictionary(
            notebooks.map { ("\($0.name)|\(($0.source_dir as NSString).expandingTildeInPath)", $0.id) },
            uniquingKeysWith: { first, _ in first }
        )
        notebooks = config.notebooks.map { incoming in
            var copy = incoming
            let key = "\(incoming.name)|\( (incoming.source_dir as NSString).expandingTildeInPath )"
            if let existingID = existingIDsByKey[key] {
                copy.id = existingID
            }
            return copy
        }
        if let currentID = selectedNotebookID,
           notebooks.contains(where: { $0.id == currentID }) {
            selectedNotebookID = currentID
        } else {
            selectedNotebookID = notebooks.first?.id
        }
    }

    // MARK: Validation

    func validateSettings() -> [String] {
        var errors: [String] = []

        switch selectedOCRProvider {
        case .mistral:
            let trimmedKey = mistralApiKey.trimmingCharacters(in: .whitespacesAndNewlines)

            if trimmedKey.isEmpty {
                errors.append("Mistral AI API key is missing.")
            } else if trimmedKey.contains(" ") || trimmedKey.count < 20 {
                errors.append("Mistral AI API key does not look valid.")
            }
        case .gemini, .claude, .openai:
            let resolvedKey = resolvedCloudApiKey(for: selectedOCRProvider)
            if resolvedKey.isEmpty {
                errors.append("\(selectedOCRProvider.displayName) API key is missing (enter it in settings or set \(selectedOCRProvider.apiKeyEnvVarName)).")
            } else if resolvedKey.contains(" ") {
                errors.append("\(selectedOCRProvider.displayName) API key does not look valid.")
            }
        case .localOllama, .hybridMarkerOlmocr:
            if localOllamaURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append("Ollama URL is missing.")
            }

            if localOllamaModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append("Ollama model is missing.")
            }

            if (parsedLocalOllamaNumCtx ?? 0) <= 0 {
                errors.append("Ollama context size must be a positive number.")
            }

            if selectedOCRProvider == .hybridMarkerOlmocr &&
                hybridMarkerCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append("Marker command is missing.")
            }
        case .none:
            break
        }

        let trimmedDefaultVault = vaultDir.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedDefaultVault.isEmpty {
            if notebooks.isEmpty || anyNotebookNeedsDefaultVault {
                errors.append("Default Obsidian vault folder is missing (required for relative folder mappings).")
            }
        } else if !isValidDirectory(trimmedDefaultVault) {
            errors.append("Default Obsidian vault folder does not exist.")
        }

        if supernoteToolPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append("supernote-tool path is missing.")
        } else if !FileManager.default.isExecutableFile(atPath: supernoteToolPath) {
            errors.append("supernote-tool path is not valid or not executable.")
        }

        if notebooks.isEmpty {
            errors.append("At least one Supernote folder must be configured.")
        }

        if openSupernotePartnerBeforeSync {
            if supernotePartnerApp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append("Supernote Partner app name/path is missing.")
            }

            if parsedSupernotePartnerSyncDelaySeconds == nil {
                errors.append("Supernote Partner sync delay must be a positive number.")
            }
        }

        for notebook in notebooks {
            if notebook.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append("A synced folder has no name.")
            }

            if notebook.source_dir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append("Supernote source folder is missing for \(notebook.name).")
            } else if !isValidDirectory(notebook.source_dir) {
                errors.append("Supernote source folder does not exist for \(notebook.name).")
            }

            if notebook.obsidian_note_folder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append("Obsidian output folder is missing for \(notebook.name).")
            }

            if notebook.attachment_folder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append("Attachment folder is missing for \(notebook.name).")
            }

            if notebook.state_file.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append("State file is missing for \(notebook.name).")
            }
        }

        return errors
    }

    var anyNotebookNeedsDefaultVault: Bool {
        if notebooks.isEmpty {
            return true
        }
        return notebooks.contains { notebook in
            !VaultPathResolver.isExplicitAbsoluteOrTilde(notebook.obsidian_note_folder)
                || !VaultPathResolver.isExplicitAbsoluteOrTilde(notebook.attachment_folder)
        }
    }

    var setupItems: [(String, Bool, String, SettingsSection)] {
        [
            (
                "Default Obsidian vault",
                isSetupStepComplete(.obsidianVault),
                vaultDir.isEmpty
                    ? (anyNotebookNeedsDefaultVault ? "Missing" : "Optional (absolute folders)")
                    : vaultDir,
                .obsidianSettings
            ),
            (
                "supernote-tool",
                isSetupStepComplete(.supernoteTool),
                supernoteToolPath.isEmpty ? "Missing" : supernoteToolPath,
                .obsidianSettings
            ),
            (
                "OCR provider",
                isSetupStepComplete(.ocrProvider),
                selectedOCRProvider.displayName,
                .ocrTasks
            ),
            (
                "Synced folders",
                isSetupStepComplete(.folders),
                "\(notebooks.count) configured",
                .folders
            )
        ]
    }

    var setupReady: Bool {
        nextSetupStep == nil
    }

    var completedSetupCount: Int {
        SetupStep.allCases.filter { isSetupStepComplete($0) }.count
    }

    var nextSetupStep: SetupStep? {
        for step in SetupStep.allCases {
            if !isSetupStepComplete(step) {
                return step
            }
        }

        return nil
    }

    func isSetupStepComplete(_ step: SetupStep) -> Bool {
        switch step {
        case .obsidianVault:
            let trimmedDefaultVault = vaultDir.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedDefaultVault.isEmpty {
                return isValidDirectory(trimmedDefaultVault)
            }
            return !notebooks.isEmpty && !anyNotebookNeedsDefaultVault
        case .supernoteTool:
            return FileManager.default.isExecutableFile(atPath: supernoteToolPath)
        case .ocrProvider:
            switch selectedOCRProvider {
            case .mistral:
                return !mistralApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .gemini, .claude, .openai:
                return !resolvedCloudApiKey(for: selectedOCRProvider).isEmpty
            case .localOllama:
                return !localOllamaURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && !localOllamaModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && (parsedLocalOllamaNumCtx ?? 0) > 0
            case .hybridMarkerOlmocr:
                return !localOllamaURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && !localOllamaModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && (parsedLocalOllamaNumCtx ?? 0) > 0
                    && !hybridMarkerCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .none:
                return true
            }
        case .folders:
            return !notebooks.isEmpty
        }
    }

    var selectedOCRProvider: OCRProvider {
        get {
            OCRProvider.normalized(from: ocrProvider)
        }
        set {
            let previous = OCRProvider.normalized(from: ocrProvider)
            ocrProvider = newValue.rawValue
            if previous != newValue {
                cloudConnectionTestMessage = ""
                cloudConnectionTestSucceeded = nil
                availableCloudModels = []
                loadAvailableModelsMessage = ""
                let trimmedModel = ocrModel.trimmingCharacters(in: .whitespacesAndNewlines)
                if previous.isCloudVLM && newValue.isCloudVLM && !trimmedModel.isEmpty {
                    let previousDefaults = Set([previous.defaultCloudModel] + previous.suggestedCloudModels)
                    if previousDefaults.contains(trimmedModel) {
                        ocrModel = ""
                    }
                }
            }
        }
    }

    var selectedOCRReasoningEffort: OCRReasoningEffort {
        get {
            OCRReasoningEffort.normalized(from: ocrReasoningEffort)
        }
        set {
            ocrReasoningEffort = newValue.rawValue
        }
    }

    var selectedAnnotatedPDFPagesMode: AnnotatedPDFPagesMode {
        get {
            AnnotatedPDFPagesMode.normalized(from: annotatedPDFPagesMode)
        }
        set {
            annotatedPDFPagesMode = newValue.rawValue
        }
    }

    var selectedAnnotatedPDFColorMode: AnnotatedPDFColorMode {
        get {
            AnnotatedPDFColorMode.normalized(from: annotatedPDFColorMode)
        }
        set {
            annotatedPDFColorMode = newValue.rawValue
        }
    }

    // MARK: Cloud VLM Helpers & Connection Test

    func effectiveCloudModel(for provider: OCRProvider) -> String {
        let trimmed = ocrModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? provider.defaultCloudModel : trimmed
    }

    func configuredCloudApiKey(for provider: OCRProvider) -> String {
        switch provider {
        case .gemini:
            return geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        case .claude:
            return anthropicApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        case .openai:
            return openaiApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        case .mistral, .localOllama, .hybridMarkerOlmocr, .none:
            return ""
        }
    }

    func environmentCloudApiKey(for provider: OCRProvider) -> String? {
        let envVar = provider.apiKeyEnvVarName
        guard !envVar.isEmpty else {
            return nil
        }

        if let processValue = ProcessInfo.processInfo.environment[envVar]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !processValue.isEmpty {
            return processValue
        }

        if let envFileValue = loadEnvValue(for: envVar)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !envFileValue.isEmpty {
            return envFileValue
        }

        return nil
    }

    func resolvedCloudApiKey(for provider: OCRProvider) -> String {
        let configured = configuredCloudApiKey(for: provider)
        if !configured.isEmpty {
            return configured
        }
        return environmentCloudApiKey(for: provider) ?? ""
    }

    func hasCloudApiKeyFromEnvironmentOnly(for provider: OCRProvider) -> Bool {
        configuredCloudApiKey(for: provider).isEmpty && environmentCloudApiKey(for: provider) != nil
    }

    func testCloudProviderConnection() async {
        let provider = selectedOCRProvider
        guard provider.isCloudVLM else {
            return
        }

        let apiKey = resolvedCloudApiKey(for: provider)
        let model = effectiveCloudModel(for: provider)

        guard !apiKey.isEmpty else {
            cloudConnectionTestSucceeded = false
            cloudConnectionTestMessage = "\(provider.displayName) API key is missing. Enter a key above or set \(provider.apiKeyEnvVarName)."
            return
        }

        isTestingCloudConnection = true
        cloudConnectionTestSucceeded = nil
        cloudConnectionTestMessage = "Testing connection to \(provider.displayName) (\(model))…"
        defer { isTestingCloudConnection = false }

        do {
            let request = try buildCloudConnectionTestRequest(
                provider: provider,
                model: model,
                apiKey: apiKey
            )
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                cloudConnectionTestSucceeded = false
                cloudConnectionTestMessage = "Unexpected non-HTTP response from \(provider.displayName)."
                return
            }

            if (200...299).contains(httpResponse.statusCode) {
                cloudConnectionTestSucceeded = true
                cloudConnectionTestMessage = "Connected to \(provider.displayName) — model '\(model)' is ready."
            } else {
                let detail = Self.extractAPIErrorMessage(from: data)
                cloudConnectionTestSucceeded = false
                switch httpResponse.statusCode {
                case 401, 403:
                    cloudConnectionTestMessage = "Invalid API key or insufficient permissions (HTTP \(httpResponse.statusCode)): \(detail)"
                case 404:
                    cloudConnectionTestMessage = "Model '\(model)' not found (HTTP 404): \(detail)"
                case 429:
                    cloudConnectionTestMessage = "Rate limit or quota exceeded (HTTP 429): \(detail)"
                default:
                    cloudConnectionTestMessage = "Connection failed (HTTP \(httpResponse.statusCode)): \(detail)"
                }
            }
        } catch {
            cloudConnectionTestSucceeded = false
            cloudConnectionTestMessage = "Connection error: \(error.localizedDescription)"
        }
    }

    func loadAvailableCloudModels() async {
        let provider = selectedOCRProvider
        guard provider.isCloudVLM else {
            return
        }

        let apiKey = resolvedCloudApiKey(for: provider)
        guard !apiKey.isEmpty else {
            availableCloudModels = []
            loadAvailableModelsSucceeded = false
            loadAvailableModelsMessage = "\(provider.displayName) API key is missing. Enter a key above or set \(provider.apiKeyEnvVarName)."
            return
        }

        isLoadingAvailableModels = true
        loadAvailableModelsSucceeded = nil
        loadAvailableModelsMessage = "Loading available \(provider.displayName) models…"
        defer { isLoadingAvailableModels = false }

        do {
            let request = try buildCloudModelListRequest(provider: provider, apiKey: apiKey)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                availableCloudModels = []
                loadAvailableModelsSucceeded = false
                loadAvailableModelsMessage = "Unexpected non-HTTP response from \(provider.displayName)."
                return
            }

            guard (200...299).contains(httpResponse.statusCode) else {
                let detail = Self.extractAPIErrorMessage(from: data)
                availableCloudModels = []
                loadAvailableModelsSucceeded = false
                loadAvailableModelsMessage = "Failed to load models (HTTP \(httpResponse.statusCode)): \(detail)"
                return
            }

            let parsedIds = Self.parseAvailableModelIds(from: data, provider: provider)
            availableCloudModels = parsedIds
            if parsedIds.isEmpty {
                loadAvailableModelsSucceeded = nil
                loadAvailableModelsMessage = "No compatible models returned by \(provider.displayName)."
            } else {
                loadAvailableModelsSucceeded = true
                loadAvailableModelsMessage = "Loaded \(parsedIds.count) model(s) from \(provider.displayName)."
            }
        } catch {
            availableCloudModels = []
            loadAvailableModelsSucceeded = false
            loadAvailableModelsMessage = "Could not load models: \(error.localizedDescription)"
        }
    }

    private func buildCloudModelListRequest(
        provider: OCRProvider,
        apiKey: String
    ) throws -> URLRequest {
        let urlString: String
        switch provider {
        case .gemini:
            urlString = "https://generativelanguage.googleapis.com/v1beta/models?pageSize=100"
        case .claude:
            urlString = "https://api.anthropic.com/v1/models?limit=100"
        case .openai:
            urlString = "https://api.openai.com/v1/models"
        case .mistral, .localOllama, .hybridMarkerOlmocr, .none:
            throw URLError(.unsupportedURL)
        }

        guard let url = URL(string: urlString) else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20

        switch provider {
        case .gemini:
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        case .claude:
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .openai:
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        case .mistral, .localOllama, .hybridMarkerOlmocr, .none:
            break
        }

        return request
    }

    private static func parseAvailableModelIds(from data: Data, provider: OCRProvider) -> [String] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        switch provider {
        case .gemini:
            guard let models = json["models"] as? [[String: Any]] else {
                return []
            }
            let ids = models.compactMap { entry -> String? in
                guard let rawName = entry["name"] as? String else { return nil }
                let cleaned = rawName.hasPrefix("models/")
                    ? String(rawName.dropFirst("models/".count))
                    : rawName
                if let methods = entry["supportedGenerationMethods"] as? [String],
                   !methods.isEmpty,
                   !methods.contains("generateContent") {
                    return nil
                }
                return cleaned.lowercased().hasPrefix("gemini") ? cleaned : nil
            }
            return Array(Set(ids)).sorted(by: >)

        case .claude:
            guard let items = json["data"] as? [[String: Any]] else {
                return []
            }
            let ids = items.compactMap { $0["id"] as? String }
            return Array(Set(ids)).sorted(by: >)

        case .openai:
            guard let items = json["data"] as? [[String: Any]] else {
                return []
            }
            let allIds = items.compactMap { $0["id"] as? String }
            let filtered = allIds.filter { id in
                let lower = id.lowercased()
                return lower.hasPrefix("gpt-")
                    || lower.hasPrefix("o1")
                    || lower.hasPrefix("o3")
                    || lower.hasPrefix("o4")
                    || lower.hasPrefix("chatgpt-")
            }
            let chosen = filtered.isEmpty ? allIds : filtered
            return Array(Set(chosen)).sorted(by: >)

        case .mistral, .localOllama, .hybridMarkerOlmocr, .none:
            return []
        }
    }

    private func buildCloudConnectionTestRequest(
        provider: OCRProvider,
        model: String,
        apiKey: String
    ) throws -> URLRequest {
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        let urlString: String

        switch provider {
        case .gemini:
            urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel)"
        case .claude:
            urlString = "https://api.anthropic.com/v1/models/\(encodedModel)"
        case .openai:
            urlString = "https://api.openai.com/v1/models/\(encodedModel)"
        case .mistral, .localOllama, .hybridMarkerOlmocr, .none:
            throw URLError(.unsupportedURL)
        }

        guard let url = URL(string: urlString) else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20

        switch provider {
        case .gemini:
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        case .claude:
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .openai:
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        case .mistral, .localOllama, .hybridMarkerOlmocr, .none:
            break
        }

        return request
    }

    private static func extractAPIErrorMessage(from data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let errorObj = json["error"] as? [String: Any],
               let message = errorObj["message"] as? String,
               !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return message.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let message = json["message"] as? String,
               !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return message.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        let rawText = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if rawText.isEmpty {
            return "No additional details returned."
        }
        return String(rawText.prefix(240))
    }

    private var parsedLocalOllamaNumCtx: Int? {
        Int(localOllamaNumCtx.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var parsedSupernotePartnerSyncDelaySeconds: Int? {
        guard let value = Int(supernotePartnerSyncDelaySeconds.trimmingCharacters(in: .whitespacesAndNewlines)),
              value > 0,
              !UInt64(value).multipliedReportingOverflow(by: 1_000_000_000).overflow
        else {
            return nil
        }

        return value
    }

    private func isValidDirectory(_ path: String) -> Bool {
        guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }

        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
        return exists && isDirectory.boolValue
    }

    // MARK: Startup

    func refreshStartAtLoginStatus() {
        if #available(macOS 13.0, *) {
            startAtLoginEnabled = SMAppService.mainApp.status == .enabled
        } else {
            startAtLoginEnabled = FileManager.default.fileExists(atPath: launchAgentURL.path)
        }
    }

    func setStartAtLogin(_ enabled: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                    startAtLoginEnabled = true
                    statusIsError = false
                    statusMessage = "Supsidian will open at login."
                    triggerSaveFeedback()
                } else {
                    try SMAppService.mainApp.unregister()
                    startAtLoginEnabled = false
                    statusIsError = false
                    statusMessage = "Supsidian will not open at login."
                    triggerSaveFeedback()
                }
            } catch {
                refreshStartAtLoginStatus()
                statusIsError = true
                statusMessage = "Failed to update login setting: \(error.localizedDescription)"
            }

            return
        }

        // Fallback for older macOS versions.
        do {
            let launchAgentsDir = launchAgentURL.deletingLastPathComponent()

            try FileManager.default.createDirectory(
                at: launchAgentsDir,
                withIntermediateDirectories: true
            )

            if enabled {
                let plist = """
                <?xml version="1.0" encoding="UTF-8"?>
                <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
                <plist version="1.0">
                <dict>
                    <key>Label</key>
                    <string>com.kulturban.supsidian.login</string>

                    <key>ProgramArguments</key>
                    <array>
                        <string>/Applications/Supsidian.app/Contents/MacOS/Supsidian</string>
                    </array>

                    <key>RunAtLoad</key>
                    <true/>
                </dict>
                </plist>
                """

                try plist.write(to: launchAgentURL, atomically: true, encoding: .utf8)
                startAtLoginEnabled = true
                statusIsError = false
                statusMessage = "Supsidian will open at login."
                triggerSaveFeedback()
            } else {
                if FileManager.default.fileExists(atPath: launchAgentURL.path) {
                    try FileManager.default.removeItem(at: launchAgentURL)
                }

                startAtLoginEnabled = false
                statusIsError = false
                statusMessage = "Supsidian will not open at login."
                triggerSaveFeedback()
            }
        } catch {
            refreshStartAtLoginStatus()
            statusIsError = true
            statusMessage = "Failed to update login setting: \(error.localizedDescription)"
        }
    }

    // MARK: Folder / File Choosers

    func chooseVaultFolder() {
        chooseFolder(title: "Choose Obsidian Vault") { url in
            if self.isInsideSupernotePartnerFolder(url.path) {
                self.statusIsError = true
                self.statusMessage = "This looks like the Supernote Partner folder. Please choose your Obsidian vault instead."
                return
            }

            self.statusIsError = false
            self.vaultDir = url.path
            self.commitAutoSave()
        }
    }

    func chooseSupernoteTool() {
        chooseFile(title: "Choose supernote-tool") { url in
            self.statusIsError = false
            self.supernoteToolPath = url.path
            self.commitAutoSave()
        }
    }

    func addNotebook() {
        chooseFolder(
            title: "Choose Supernote Folder",
            initialDirectory: suggestedSupernotePartnerFolderURL()
        ) { url in
            let folderName = url.lastPathComponent
            let safeName = folderName.isEmpty ? "Supernote" : folderName
            let stateName = "processed_\(Self.slugify(safeName)).json"

            let notebook = NotebookConfig(
                name: safeName,
                source_dir: url.path,
                obsidian_note_folder: safeName,
                attachment_folder: "Attachments/Supernote/\(safeName)",
                state_file: stateName
            )

            self.notebooks.append(notebook)
            self.selectedNotebookID = notebook.id
            self.statusIsError = false
            self.statusMessage = "Added folder: \(safeName)"
            self.commitAutoSave()
        }
    }

    var selectedNotebook: NotebookConfig? {
        if let id = selectedNotebookID,
           let match = notebooks.first(where: { $0.id == id }) {
            return match
        }
        return notebooks.first
    }

    func removeNotebook(_ notebook: NotebookConfig) {
        _ = SafeCollectionHelper.removeItem(
            id: notebook.id,
            from: &notebooks,
            selectedID: &selectedNotebookID
        )
        statusIsError = false
        statusMessage = "Removed folder."
        commitAutoSave()
    }

    // MARK: Custom OCR Instructions

    var selectedCustomOCRInstruction: CustomOCRInstructionItem? {
        if let id = selectedInstructionID,
           let match = customOCRInstructions.first(where: { $0.id == id }) {
            return match
        }
        return customOCRInstructions.first
    }

    func loadExampleOCRInstruction(_ template: CustomOCRInstructionItem) {
        if let existing = customOCRInstructions.first(where: { $0.id == template.id }) {
            selectedInstructionID = existing.id
            statusIsError = false
            statusMessage = "Selected example prompt '\(existing.name)'."
            return
        }

        let item = CustomOCRInstructionItem(
            id: template.id,
            name: template.name,
            enabled: false,
            instruction: template.instruction
        )
        customOCRInstructions.append(item)
        selectedInstructionID = item.id
        statusIsError = false
        statusMessage = "Loaded example prompt '\(item.name)' (inactive)."
        commitAutoSave()
    }

    func addCustomOCRInstruction() {
        let nextIndex = customOCRInstructions.count + 1
        let item = CustomOCRInstructionItem(
            name: "Instruction \(nextIndex)",
            enabled: true,
            instruction: ""
        )
        customOCRInstructions.append(item)
        selectedInstructionID = item.id
        statusIsError = false
        statusMessage = "Added custom OCR instruction tab."
        commitAutoSave()
    }

    func removeCustomOCRInstruction(_ item: CustomOCRInstructionItem) {
        _ = SafeCollectionHelper.removeItem(
            id: item.id,
            from: &customOCRInstructions,
            selectedID: &selectedInstructionID
        )
        statusIsError = false
        statusMessage = "Removed instruction '\(item.name)'."
        commitAutoSave()
    }

    func exportCustomOCRInstruction(_ item: CustomOCRInstructionItem) {
        let panel = NSSavePanel()
        panel.title = "Save Custom OCR Instruction"
        panel.allowedContentTypes = [.json, .plainText]
        let slug = Self.slugify(item.name.isEmpty ? "ocr_instruction" : item.name)
        panel.nameFieldStringValue = "\(slug).json"

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        do {
            if url.pathExtension.lowercased() == "json" {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try encoder.encode(item)
                try data.write(to: url, options: [.atomic])
            } else {
                try item.instruction.write(to: url, atomically: true, encoding: .utf8)
            }
            statusIsError = false
            statusMessage = "Saved instruction '\(item.name)' to \(url.lastPathComponent)."
        } catch {
            statusIsError = true
            statusMessage = "Failed to save instruction: \(error.localizedDescription)"
        }
    }

    func importCustomOCRInstruction() {
        let panel = NSOpenPanel()
        panel.title = "Load Custom OCR Instruction"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json, .plainText]

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        do {
            let data = try Data(contentsOf: url)
            if url.pathExtension.lowercased() == "json",
               let decoded = try? JSONDecoder().decode(CustomOCRInstructionItem.self, from: data) {
                let imported = CustomOCRInstructionItem(
                    id: UUID().uuidString,
                    name: decoded.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? url.deletingPathExtension().lastPathComponent
                        : decoded.name,
                    enabled: decoded.enabled,
                    instruction: decoded.instruction
                )
                customOCRInstructions.append(imported)
                selectedInstructionID = imported.id
                statusIsError = false
                statusMessage = "Loaded instruction '\(imported.name)'."
                commitAutoSave()
                return
            }

            let rawText = String(data: data, encoding: .utf8) ?? ""
            let imported = CustomOCRInstructionItem(
                name: url.deletingPathExtension().lastPathComponent,
                enabled: true,
                instruction: rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            customOCRInstructions.append(imported)
            selectedInstructionID = imported.id
            statusIsError = false
            statusMessage = "Loaded instruction '\(imported.name)'."
            commitAutoSave()
        } catch {
            statusIsError = true
            statusMessage = "Failed to load instruction: \(error.localizedDescription)"
        }
    }

    func chooseSupernoteFolder(for notebook: NotebookConfig) {
        guard notebooks.contains(where: { $0.id == notebook.id }) else {
            return
        }

        chooseFolder(
            title: "Choose Supernote Folder",
            initialDirectory: suggestedSupernotePartnerFolderURL()
        ) { url in
            guard let currentIndex = self.notebooks.firstIndex(where: { $0.id == notebook.id }) else {
                return
            }
            self.notebooks[currentIndex].source_dir = url.path

            if self.notebooks[currentIndex].name.isEmpty {
                self.notebooks[currentIndex].name = url.lastPathComponent
            }
            self.commitAutoSave()
        }
    }

    func chooseObsidianFolder(for notebook: NotebookConfig) {
        guard let index = notebooks.firstIndex(where: { $0.id == notebook.id }) else {
            return
        }

        let startURL = VaultPathResolver.resolveTargetDirectory(
            folder: notebooks[index].obsidian_note_folder,
            defaultVaultDir: vaultDir
        ) ?? obsidianVaultURL()

        chooseFolder(
            title: "Choose Obsidian Destination Folder (Any Vault)",
            initialDirectory: startURL,
            canCreateDirectories: true
        ) { url in
            guard let currentIndex = self.notebooks.firstIndex(where: { $0.id == notebook.id }) else {
                return
            }
            let formatted = VaultPathResolver.formatStoredFolderPath(
                chosenURL: url,
                defaultVaultDir: self.vaultDir,
                allowDotForVaultRoot: true
            )
            self.notebooks[currentIndex].obsidian_note_folder = formatted
            self.commitAutoSave()
        }
    }

    func chooseAttachmentFolder(for notebook: NotebookConfig) {
        guard let index = notebooks.firstIndex(where: { $0.id == notebook.id }) else {
            return
        }

        let noteTargetURL = VaultPathResolver.resolveTargetDirectory(
            folder: notebooks[index].obsidian_note_folder,
            defaultVaultDir: vaultDir
        )
        let effectiveVaultRoot: URL? = {
            if let noteTargetURL {
                return VaultPathResolver.findVaultRoot(for: noteTargetURL, fallbackVaultDir: vaultDir)
            }
            return obsidianVaultURL()
        }()

        let startURL: URL? = {
            let rawAtt = notebooks[index].attachment_folder.trimmingCharacters(in: .whitespacesAndNewlines)
            if VaultPathResolver.isExplicitAbsoluteOrTilde(rawAtt),
               let absAtt = VaultPathResolver.expandedStandardizedURL(for: rawAtt),
               FileManager.default.fileExists(atPath: absAtt.path) {
                return absAtt
            }
            if let effectiveVaultRoot {
                let candidate = rawAtt.isEmpty ? effectiveVaultRoot : effectiveVaultRoot.appendingPathComponent(rawAtt)
                if FileManager.default.fileExists(atPath: candidate.path) {
                    return candidate
                }
                return effectiveVaultRoot
            }
            return obsidianVaultURL()
        }()

        chooseFolder(
            title: "Choose Attachment Folder in Vault",
            initialDirectory: startURL,
            canCreateDirectories: true
        ) { url in
            guard let currentIndex = self.notebooks.firstIndex(where: { $0.id == notebook.id }) else {
                return
            }
            if let effectiveVaultRoot {
                let formatted = VaultPathResolver.formatStoredAttachmentPath(
                    chosenURL: url,
                    effectiveVaultRoot: effectiveVaultRoot
                )
                self.notebooks[currentIndex].attachment_folder = formatted.isEmpty ? "." : formatted
            } else {
                self.notebooks[currentIndex].attachment_folder = url.resolvingSymlinksInPath().standardizedFileURL.path
            }
            self.commitAutoSave()
        }
    }

    private func chooseFolder(
        title: String,
        initialDirectory: URL? = nil,
        canCreateDirectories: Bool = false,
        completion: (URL) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = canCreateDirectories
        panel.allowsMultipleSelection = false
        panel.directoryURL = initialDirectory

        if panel.runModal() == .OK, let url = panel.url {
            completion(normalizeSupernoteFolder(url))
        }
    }

    private func obsidianVaultURL() -> URL? {
        guard !vaultDir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        return URL(fileURLWithPath: vaultDir)
    }

    private func suggestedSupernotePartnerFolderURL() -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser

        let candidates = [
            home
                .appendingPathComponent("Library")
                .appendingPathComponent("Containers")
                .appendingPathComponent("com.ratta.supernote")
                .appendingPathComponent("Data")
                .appendingPathComponent("Documents"),

            home
                .appendingPathComponent("Library")
                .appendingPathComponent("Containers")
                .appendingPathComponent("com.ratta.supernote.mac")
                .appendingPathComponent("Data")
                .appendingPathComponent("Documents"),

            home
                .appendingPathComponent("Library")
                .appendingPathComponent("Containers")
                .appendingPathComponent("Supernote Partner")
                .appendingPathComponent("Data")
                .appendingPathComponent("Documents"),

            home
                .appendingPathComponent("Library")
                .appendingPathComponent("Application Support")
                .appendingPathComponent("Supernote Partner"),

            home
                .appendingPathComponent("Library")
                .appendingPathComponent("Application Support")
                .appendingPathComponent("com.ratta.supernote")
        ]

        for candidate in candidates {
            if containsSupernoteNotes(candidate) {
                return candidate
            }
        }

        for candidate in candidates {
            if isDirectory(candidate) {
                return candidate
            }
        }

        return home
    }

    private func containsSupernoteNotes(_ url: URL) -> Bool {
        guard isDirectory(url) else {
            return false
        }

        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return false
        }

        for case let fileURL as URL in enumerator {
            if fileURL.pathExtension.lowercased() == "note" {
                return true
            }
        }

        return false
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(
            atPath: url.path,
            isDirectory: &isDirectory
        )

        return exists && isDirectory.boolValue
    }

    private func chooseFile(title: String, completion: (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        if panel.runModal() == .OK, let url = panel.url {
            completion(url)
        }
    }

    private func relativeToVault(url: URL) -> String {
        guard !vaultDir.isEmpty else {
            return url.path
        }

        let vaultPath = URL(fileURLWithPath: vaultDir).standardizedFileURL.path
        let chosenPath = url.standardizedFileURL.path

        if chosenPath == vaultPath {
            return ""
        }

        if chosenPath.hasPrefix(vaultPath + "/") {
            return String(chosenPath.dropFirst(vaultPath.count + 1))
        }

        return chosenPath
    }



    private func isInsideSupernotePartnerFolder(_ path: String) -> Bool {
        path.contains("/Library/Containers/com.ratta.supernote/")
    }

    private func normalizeSupernoteFolder(_ url: URL) -> URL {
        // If the user chooses .../Supernote, use .../Supernote/Note automatically.
        if url.lastPathComponent == "Supernote" {
            let noteURL = url.appendingPathComponent("Note")
            var isDirectory: ObjCBool = false

            if FileManager.default.fileExists(atPath: noteURL.path, isDirectory: &isDirectory),
               isDirectory.boolValue {
                return noteURL
            }
        }

        return url
    }

    var suggestedSupernoteFolderPath: String {
        if let url = findDefaultSupernoteNoteFolder() {
            return url.path
        }

        return "Default Supernote Partner folder not found yet. Open Supernote Partner and sync once."
    }

    private func findDefaultSupernoteNoteFolder() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser

        let supernoteBase = home
            .appendingPathComponent("Library")
            .appendingPathComponent("Containers")
            .appendingPathComponent("com.ratta.supernote")
            .appendingPathComponent("Data")
            .appendingPathComponent("Library")
            .appendingPathComponent("Application Support")
            .appendingPathComponent("com.ratta.supernote")

        guard let userFolders = try? FileManager.default.contentsOfDirectory(
            at: supernoteBase,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        let candidates = userFolders
            .map {
                $0
                    .appendingPathComponent("Supernote")
                    .appendingPathComponent("Note")
            }
            .filter { url in
                var isDirectory: ObjCBool = false
                return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                    && isDirectory.boolValue
            }

        return candidates.sorted { $0.path < $1.path }.first
    }

    private func chooseSupernoteFolder(title: String, completion: (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false

        if let defaultFolder = findDefaultSupernoteNoteFolder() {
            panel.directoryURL = defaultFolder
        }

        if panel.runModal() == .OK, let url = panel.url {
            completion(url)
        }
    }

    // MARK: External Help

    func openMistralApiKeyPage() {
        if let url = URL(string: "https://admin.mistral.ai/organization/api-keys") {
            NSWorkspace.shared.open(url)
        }
    }

    func openOllamaDownloadPage() {
        if let url = URL(string: "https://ollama.com/download") {
            NSWorkspace.shared.open(url)
        }
    }

    func openSupernoteToolHelp() {
        if let url = URL(string: "https://github.com/jya-dev/supernote-tool") {
            NSWorkspace.shared.open(url)
        }
    }

    func autoDetectSupernoteTool() {
        let candidates = [
            "/opt/homebrew/bin/supernote-tool",
            "/usr/local/bin/supernote-tool",
            "\(FileManager.default.homeDirectoryForCurrentUser.path)/supernote-obsidian-sync/.venv/bin/supernote-tool"
        ]

        for candidate in candidates {
            if FileManager.default.isExecutableFile(atPath: candidate) {
                supernoteToolPath = candidate
                statusIsError = false
                statusMessage = "supernote-tool found."
                commitAutoSave()
                return
            }
        }

        if let detected = runWhich("supernote-tool") {
            supernoteToolPath = detected
            statusIsError = false
            statusMessage = "supernote-tool found."
            commitAutoSave()
            return
        }

        statusIsError = true
        statusMessage = "supernote-tool not found. Use the install guide or Choose…"
    }

    func fetchInstalledOllamaModels() async -> OllamaModelQueryResult {
        if let tagsURL = LocalModelCatalog.ollamaTagsURL(from: localOllamaURL) {
            var request = URLRequest(url: tagsURL)
            request.timeoutInterval = 2.5

            if let (data, response) = try? await URLSession.shared.data(for: request),
               let http = response as? HTTPURLResponse,
               (200..<300).contains(http.statusCode),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let models = json["models"] as? [[String: Any]] {
                let names = Set(models.compactMap { entry -> String? in
                    guard let name = entry["name"] as? String else { return nil }
                    let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    return cleaned.isEmpty ? nil : cleaned
                })
                return .available(names)
            }
        }

        guard let ollamaPath = resolveExecutable("ollama") else {
            return .ollamaNotInstalled
        }

        let listResult = await runProcessCapture(executable: ollamaPath, arguments: ["list"])
        guard listResult.exitCode == 0 else {
            return .ollamaNotRunning
        }

        var names = Set<String>()
        for line in listResult.output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.uppercased().hasPrefix("NAME") {
                continue
            }
            if let firstToken = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).first {
                names.insert(String(firstToken))
            }
        }
        return .available(names)
    }

    func checkLocalOCRDependencies() async {
        guard !isRunningLocalOCRCommand else { return }

        isRunningLocalOCRCommand = true
        localOCRStatusMessage = "Checking local OCR setup…"
        defer {
            isRunningLocalOCRCommand = false
        }

        let model = localOllamaModelName

        guard let ollamaPath = resolveExecutable("ollama") else {
            localOCRStatusMessage = """
            [Error] Ollama not found.
            Install Ollama first, then run: ollama pull \(model)
            """
            return
        }

        var lines = ["[OK] Ollama found: \(ollamaPath)"]

        let listResult = await runProcessCapture(
            executable: ollamaPath,
            arguments: ["list"]
        )

        if listResult.exitCode == 0 {
            if listResult.output.contains(model) {
                lines.append("[OK] Ollama model installed: \(model)")
            } else {
                lines.append("[Missing] Ollama model missing: \(model)")
                lines.append("Run: ollama pull \(model)")
            }

            let fallbackModel = localOllamaFallbackModelName
            if !fallbackModel.isEmpty {
                if listResult.output.contains(fallbackModel) {
                    lines.append("[OK] Ollama fallback model installed: \(fallbackModel)")
                } else {
                    lines.append("[Warning] Ollama fallback model missing: \(fallbackModel)")
                    lines.append("Run: ollama pull \(fallbackModel)")
                }
            }
        } else {
            lines.append("[Error] Could not list Ollama models.")
            lines.append(listResult.output.isEmpty ? "Make sure Ollama is running." : listResult.output)
        }

        if selectedOCRProvider == .hybridMarkerOlmocr {
            let markerCommand = hybridMarkerCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "marker_single"
                : hybridMarkerCommand.trimmingCharacters(in: .whitespacesAndNewlines)

            if let markerPath = resolveExecutable(markerCommand) {
                lines.append("[OK] Marker command found: \(markerPath)")
            } else {
                lines.append("[Missing] Marker command not found: \(markerCommand)")
                lines.append("Use an absolute hybrid_marker_command path if the app cannot find marker_single.")
            }
        }

        if isQwen3VLThinkingModelWarning {
            lines.append("[Warning] '\(model)' is a thinking variant that can burn all output tokens and return empty OCR pages. Use 'qwen3.5:9b' or 'qwen3-vl:8b-instruct' instead.")
        }

        localOCRStatusMessage = lines.joined(separator: "\n")
    }

    func installOllamaModel() async {
        guard !isRunningLocalOCRCommand else { return }

        let model = localOllamaModelName

        guard let ollamaPath = resolveExecutable("ollama") else {
            localOCRStatusMessage = """
            [Error] Ollama was not found.
            Install Ollama first, then try again.
            """
            return
        }

        isRunningLocalOCRCommand = true
        isInstallingOllamaModel = true
        ollamaInstallProgress = nil
        localOCRStatusMessage = "Installing Ollama model… This can take a while.\n\(model)"

        final class PullStateGuard: @unchecked Sendable {
            private let lock = NSLock()
            private var finished = false

            nonisolated init() {}

            nonisolated var isFinished: Bool {
                lock.lock()
                defer { lock.unlock() }
                return finished
            }

            nonisolated func markFinished() {
                lock.lock()
                finished = true
                lock.unlock()
            }
        }

        let stateGuard = PullStateGuard()

        let result = await runProcessCapture(
            executable: ollamaPath,
            arguments: ["pull", model],
            onOutputChunk: { [weak self] recentChunk in
                guard !stateGuard.isFinished,
                      let snapshot = Self.parseOllamaPullProgress(from: recentChunk)
                else {
                    return
                }

                Task { @MainActor [weak self] in
                    guard let self, !stateGuard.isFinished else { return }
                    if let fraction = snapshot.fractionCompleted {
                        if let current = self.ollamaInstallProgress {
                            self.ollamaInstallProgress = max(current, fraction)
                        } else {
                            self.ollamaInstallProgress = fraction
                        }
                    }
                    if !snapshot.statusLine.isEmpty {
                        self.localOCRStatusMessage = "Installing Ollama model: \(model)\n\(snapshot.statusLine)"
                    }
                }
            }
        )

        stateGuard.markFinished()
        isInstallingOllamaModel = false
        isRunningLocalOCRCommand = false

        if result.exitCode == 0 {
            ollamaInstallProgress = 1.0
            localOCRStatusMessage = "[OK] Ollama model installed: \(model)"
        } else {
            ollamaInstallProgress = nil
            let cleanOutput = Self.stripANSIEscapeCodes(from: result.output)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            localOCRStatusMessage = """
            [Error] Failed to install Ollama model: \(model)
            \(cleanOutput)
            """
        }
    }

    func installMarker() async {
        guard !isRunningLocalOCRCommand else { return }

        isRunningLocalOCRCommand = true
        defer {
            isRunningLocalOCRCommand = false
        }

        let projectDirectory = markerProjectDirectory
        let markerVenvDirectory = "\(projectDirectory)/.venv-marker-ocr"
        let venvPython = "\(markerVenvDirectory)/bin/python"
        let markerPath = "\(markerVenvDirectory)/bin/marker_single"

        let pythonCandidates = [
            "/opt/homebrew/bin/python3.12",
            "/usr/local/bin/python3.12"
        ]

        let pythonPath = pythonCandidates.first {
            FileManager.default.isExecutableFile(atPath: $0)
        } ?? runWhich("python3.12")

        guard let pythonPath else {
            localOCRStatusMessage = "[Error] Python 3.12 was not found. Install it first with: brew install python@3.12"
            return
        }

        localOCRStatusMessage = """
        Installing Marker into local project environment…
        \(markerVenvDirectory)
        """

        let venvResult = await runProcessCapture(
            executable: pythonPath,
            arguments: ["-m", "venv", markerVenvDirectory]
        )
        guard venvResult.exitCode == 0 else {
            localOCRStatusMessage = """
            [Error] Failed to create Marker Python environment.
            \(venvResult.output)
            """
            return
        }

        localOCRStatusMessage = "Upgrading pip in Marker environment…"
        let pipUpgradeResult = await runProcessCapture(
            executable: venvPython,
            arguments: ["-m", "pip", "install", "--upgrade", "pip"]
        )
        guard pipUpgradeResult.exitCode == 0 else {
            localOCRStatusMessage = """
            [Error] Failed to upgrade pip in Marker environment.
            \(pipUpgradeResult.output)
            """
            return
        }

        localOCRStatusMessage = "Installing Marker… This can take a while."
        let markerInstallResult = await runProcessCapture(
            executable: venvPython,
            arguments: ["-m", "pip", "install", "marker-pdf"]
        )
        guard markerInstallResult.exitCode == 0 else {
            localOCRStatusMessage = """
            [Error] Failed to install Marker.
            \(markerInstallResult.output)
            """
            return
        }

        if FileManager.default.isExecutableFile(atPath: markerPath) {
            hybridMarkerCommand = markerPath
            localOCRStatusMessage = "[OK] Marker installed. Marker command set to: \(markerPath)"
            commitAutoSave()
        } else {
            localOCRStatusMessage = """
            Marker install finished, but marker_single was not found at:
            \(markerPath)

            \(markerInstallResult.output)
            """
        }
    }

    // MARK: Utility

    var localOllamaModelName: String {
        let trimmed = localOllamaModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "qwen3.5:9b" : trimmed
    }

    var localOllamaFallbackModelName: String {
        localOllamaFallbackModel.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isQwen3VLThinkingModelWarning: Bool {
        let lower = localOllamaModelName.lowercased()
        return lower.contains("qwen3-vl") && !lower.contains("-instruct")
    }

    private var markerProjectDirectory: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("supernote-obsidian-sync")
            .path
    }

    private func loadEnvValue(for key: String) -> String? {
        guard FileManager.default.fileExists(atPath: envURL.path),
              let text = try? String(contentsOf: envURL, encoding: .utf8)
        else {
            return nil
        }

        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("\(key)=") {
                return String(line.dropFirst(key.count + 1))
            }
        }

        return nil
    }

    private func runWhich(_ command: String) -> String? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        task.arguments = [command]

        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()

        do {
            try task.run()
            task.waitUntilExit()

            guard task.terminationStatus == 0 else {
                return nil
            }

            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)

            return output?.isEmpty == false ? output : nil
        } catch {
            return nil
        }
    }

    private func resolveExecutable(_ command: String) -> String? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        if trimmed.hasPrefix("/"),
           FileManager.default.isExecutableFile(atPath: trimmed) {
            return trimmed
        }

        if let detected = runWhich(trimmed) {
            return detected
        }

        let commandName = URL(fileURLWithPath: trimmed).lastPathComponent
        let candidates = [
            "/opt/homebrew/bin/\(commandName)",
            "/usr/local/bin/\(commandName)",
            "/usr/bin/\(commandName)",
            "/bin/\(commandName)"
        ]

        return candidates.first {
            FileManager.default.isExecutableFile(atPath: $0)
        }
    }

    private nonisolated func runProcessCapture(
        executable: String,
        arguments: [String],
        onOutputChunk: (@Sendable (String) -> Void)? = nil
    ) async -> (exitCode: Int32, output: String) {
        await Task.detached(priority: .userInitiated) {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: executable)
            task.arguments = arguments

            let outputPipe = Pipe()
            let errorPipe = Pipe()
            task.standardOutput = outputPipe
            task.standardError = errorPipe

            let stdoutCollector = ProcessChunkCollector(onOutputChunk: onOutputChunk)
            let stderrCollector = ProcessChunkCollector(onOutputChunk: onOutputChunk)
            let outputHandle = outputPipe.fileHandleForReading
            let errorHandle = errorPipe.fileHandleForReading

            outputHandle.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                } else {
                    stdoutCollector.append(chunk)
                }
            }

            errorHandle.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                } else {
                    stderrCollector.append(chunk)
                }
            }

            defer {
                outputHandle.readabilityHandler = nil
                errorHandle.readabilityHandler = nil
            }

            do {
                try task.run()
                task.waitUntilExit()

                outputHandle.readabilityHandler = nil
                errorHandle.readabilityHandler = nil

                let remainingOut = outputHandle.readDataToEndOfFile()
                let remainingErr = errorHandle.readDataToEndOfFile()

                let output = stdoutCollector.finish(remainingChunk: remainingOut)
                let error = stderrCollector.finish(remainingChunk: remainingErr)
                let combined = [output, error]
                    .joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                if combined.count > 3000 {
                    return (task.terminationStatus, String(combined.suffix(3000)))
                }

                return (task.terminationStatus, combined)
            } catch {
                outputHandle.readabilityHandler = nil
                errorHandle.readabilityHandler = nil
                return (-1, error.localizedDescription)
            }
        }.value
    }

    nonisolated static func stripANSIEscapeCodes(from text: String) -> String {
        var result = text
        let patterns = [
            "\\u{001B}\\[[0-9;?]*[ -/]*[@-~]",
            "\\u{001B}\\][^\\u{0007}\\u{001B}]*(?:\\u{0007}|\\u{001B}\\\\)",
            "\\u{001B}[@-Z\\\\-_]"
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(result.startIndex..<result.endIndex, in: result)
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
            }
        }
        return result
    }

    nonisolated static func parseOllamaPullProgress(
        from rawChunk: String
    ) -> (fractionCompleted: Double?, statusLine: String)? {
        // Turn cursor-positioning CSI sequences into carriage returns so line updates split cleanly.
        var normalized = rawChunk
        if let cursorRegex = try? NSRegularExpression(pattern: "\\u{001B}\\[[0-9;]*[GKJ]") {
            let range = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
            normalized = cursorRegex.stringByReplacingMatches(in: normalized, range: range, withTemplate: "\r")
        }

        let stripped = stripANSIEscapeCodes(from: normalized)
        let rawSegments = stripped.components(separatedBy: CharacterSet(charactersIn: "\r\n"))

        var latestStatusLine = ""
        var latestFraction: Double? = nil
        let percentRegex = try? NSRegularExpression(pattern: "(?:^|\\s)(\\d{1,3})\\s*%")
        let barRegex = try? NSRegularExpression(pattern: "(?:▕[^▏]*▏|\\[[=#>\\s.-]+\\]|[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏])")
        let spaceRegex = try? NSRegularExpression(pattern: "\\s{2,}")

        for segment in rawSegments {
            var cleaned = segment
            if let barRegex {
                let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
                cleaned = barRegex.stringByReplacingMatches(in: cleaned, range: range, withTemplate: " ")
            }
            if let spaceRegex {
                let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
                cleaned = spaceRegex.stringByReplacingMatches(in: cleaned, range: range, withTemplate: " ")
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }

            latestStatusLine = cleaned

            if let percentRegex {
                let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
                let matches = percentRegex.matches(in: cleaned, range: range)
                if let lastMatch = matches.last,
                   lastMatch.numberOfRanges > 1,
                   let valueRange = Range(lastMatch.range(at: 1), in: cleaned),
                   let percentValue = Int(cleaned[valueRange]) {
                    let clamped = min(max(percentValue, 0), 100)
                    latestFraction = Double(clamped) / 100.0
                }
            }

            let lower = cleaned.lowercased()
            if lower.contains("verifying sha256")
                || lower.contains("writing manifest")
                || lower == "success" {
                latestFraction = 1.0
            } else if lower.contains("pulling manifest") && latestFraction == nil {
                latestFraction = 0.0
            }
        }

        guard !latestStatusLine.isEmpty || latestFraction != nil else {
            return nil
        }

        return (latestFraction, latestStatusLine)
    }

    private static func slugify(_ value: String) -> String {
        let lowered = value.lowercased()
        let mapped = lowered.map { character -> Character in
            character.isLetter || character.isNumber ? character : "_"
        }

        return String(mapped)
            .split(separator: "_")
            .joined(separator: "_")
    }
}

// MARK: - Main Settings Window

struct SettingsView: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        HStack(spacing: 0) {
            sidebar

            Divider()

            detailView
        }
        .frame(width: 980, height: 720)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Supsidian")
                    .font(.title2)
                    .bold()

                Text("Settings")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)

            VStack(spacing: 6) {
                ForEach(SettingsSection.allCases) { section in
                    sidebarItem(section)
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            setupMiniStatus
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
        }
        .frame(width: 235)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func sidebarItem(_ section: SettingsSection) -> some View {
        let isSelected = model.selectedSection == section

        return HStack(spacing: 10) {
            Image(systemName: section.icon)
                .frame(width: 20)
                .foregroundColor(isSelected ? .accentColor : .primary)

            VStack(alignment: .leading, spacing: 2) {
                Text(section.rawValue)
                    .font(.headline)
                    .foregroundColor(.primary)

                Text(section.subtitle)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
        )
        .onTapGesture {
            model.selectedSection = section
        }
    }

    private var setupMiniStatus: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: model.setupReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundColor(model.setupReady ? .green : .orange)

                Text(model.setupReady ? "Ready to sync" : "Setup incomplete")
                    .font(.headline)
            }

            Text(model.setupReady ? "All required settings look good." : "Some required settings need attention.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
    }

    private var detailView: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    pageHeader

                    switch model.selectedSection {
                    case .setup:
                        setupPage
                    case .obsidianSettings:
                        obsidianSettingsPage
                    case .folders:
                        foldersPage
                    case .ocrTasks:
                        ocrTasksPage
                    case .advanced:
                        advancedPage
                    case .diagnostics:
                        diagnosticsPage
                    }
                }
                .padding(28)
            }

            Divider()

            bottomBar
        }
    }

    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.selectedSection.rawValue)
                .font(.largeTitle)
                .bold()

            Text(model.selectedSection.subtitle)
                .font(.callout)
                .foregroundColor(.secondary)
        }
    }

    // MARK: Pages

    private var setupPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsCard(
                title: model.setupReady ? "Setup Complete" : "First-Time Setup",
                description: model.setupReady
                    ? "Everything required is configured. Future changes can be made in the other settings sections."
                    : "Complete one step at a time. When a step is finished, the next card appears automatically."
            ) {
                VStack(alignment: .leading, spacing: 16) {
                    setupStepDots

                    if let step = model.nextSetupStep {
                        HStack(spacing: 10) {
                            Image(systemName: step.icon)
                                .foregroundColor(.accentColor)

                            Text("Step \(step.number) of \(SetupStep.allCases.count)")
                                .font(.headline)

                            Spacer()
                        }

                        Text(step.title)
                            .font(.title2)
                            .bold()

                        Text(step.description)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)

                            Text("Ready to sync")
                                .font(.title2)
                                .bold()
                        }

                        Text("All required setup steps are complete. You can now run sync or start the watcher from the menu bar.")
                            .font(.footnote)
                            .foregroundColor(.secondary)

                        Button("Run Diagnose") {
                            if model.savedSettingsExist {
                                CommandRunner.shared.runAndShow(["--diagnose"], title: "Diagnostics")
                            } else {
                                model.statusMessage = "Save settings first to enable diagnostics."
                            }
                        }
                        .disabled(!model.savedSettingsExist)
                    }
                }
            }

            if let step = model.nextSetupStep {
                setupStepCard(step)
            }
        }
    }

    private var setupStepDots: some View {
        HStack(spacing: 8) {
            ForEach(SetupStep.allCases) { step in
                Circle()
                    .fill(model.isSetupStepComplete(step) ? Color.green : (model.nextSetupStep == step ? Color.accentColor : Color.secondary.opacity(0.25)))
                    .frame(width: model.nextSetupStep == step ? 11 : 8, height: model.nextSetupStep == step ? 11 : 8)
                    .animation(.easeInOut(duration: 0.18), value: model.nextSetupStep?.id)
            }
        }
    }

    @ViewBuilder
    private func setupStepCard(_ step: SetupStep) -> some View {
        switch step {
        case .obsidianVault:
            SettingsCard(
                title: "Choose your Obsidian vault",
                description: "Select the root folder of your Obsidian vault. Synced Markdown files and attachments will be saved inside this vault."
            ) {
                SettingField(
                    title: "Vault folder",
                    text: $model.vaultDir,
                    buttonTitle: "Choose…",
                    action: model.chooseVaultFolder
                )

                Text("After choosing a valid vault folder, the next setup step will appear automatically.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

        case .supernoteTool:
            SettingsCard(
                title: "Connect supernote-tool",
                description: "supernote-tool converts Supernote .note files into PDFs before OCR. The app cannot process notes without it."
            ) {
                SettingField(
                    title: "supernote-tool path",
                    text: $model.supernoteToolPath,
                    buttonTitle: "Choose…",
                    action: model.chooseSupernoteTool
                )

                HStack {
                    Button("Auto-detect") {
                        model.autoDetectSupernoteTool()
                    }

                    Button("Get supernote-tool for Obsidian") {
                        model.openSupernoteToolHelp()
                    }
                }

                Text("After a valid executable path is found, the next setup step will appear automatically.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

        case .ocrProvider:
            SettingsCard(
                title: "Choose OCR provider",
                description: "Choose how Supsidian should turn your handwritten Supernote notes into searchable Markdown text."
            ) {
                ocrProviderSettingsContent(showCustomInstruction: false)

                Text("After the selected OCR provider has its required fields, the final setup step will appear automatically.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

        case .folders:
            SettingsCard(
                title: "Add a Supernote folder",
                description: "Choose which Supernote folder should sync, and where it should appear in Obsidian."
            ) {
                tabbedNotebooksSection(
                    emptyMessage: "Add at least one Supernote folder to finish setup."
                )

                Text("Suggested Supernote Partner folder:")
                    .font(.footnote)
                    .foregroundColor(.secondary)

                Text(model.suggestedSupernoteFolderPath)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)

                Text("After adding at least one folder, setup is complete.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var obsidianSettingsPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsCard(
                title: "Obsidian Vault",
                description: "Choose the root folder of your Obsidian vault. All synced Markdown files and attachments will be saved relative to this folder."
            ) {
                SettingField(
                    title: "Vault folder",
                    text: $model.vaultDir,
                    buttonTitle: "Choose…",
                    action: model.chooseVaultFolder
                )
            }

            SettingsCard(
                title: "supernote-tool",
                description: "Required to convert Supernote .note files into PDFs before OCR. Without this tool, the sync app cannot process your notes."
            ) {
                SettingField(
                    title: "supernote-tool path",
                    text: $model.supernoteToolPath,
                    buttonTitle: "Choose…",
                    action: model.chooseSupernoteTool
                )

                HStack {
                    Button("Auto-detect") {
                        model.autoDetectSupernoteTool()
                    }

                    Button("Get supernote-tool for Obsidian") {
                        model.openSupernoteToolHelp()
                    }
                }
            }
        }
    }

    private var foldersPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsCard(
                title: "Synced Supernote Folders",
                description: "Each tab represents one synced Supernote folder. Click + to add a new folder tab."
            ) {
                tabbedNotebooksSection(
                    emptyMessage: "Add a Supernote folder to start syncing it to Obsidian."
                )
            }
        }
    }

    @ViewBuilder
    private func tabbedNotebooksSection(emptyMessage: String) -> some View {
        if model.notebooks.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                EmptyStateView(
                    icon: "folder.badge.plus",
                    title: "No folders configured",
                    message: emptyMessage
                )

                Button("+ Add Supernote Folder") {
                    model.addNotebook()
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.notebooks) { notebook in
                            let isSelected = model.selectedNotebook?.id == notebook.id
                            let tabTitle = notebook.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? "Unnamed Folder"
                                : notebook.name

                            Button {
                                model.selectedNotebookID = notebook.id
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: isSelected ? "folder.fill" : "folder")
                                        .font(.caption)
                                    Text(tabTitle)
                                        .font(.subheadline)
                                        .fontWeight(isSelected ? .semibold : .regular)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .foregroundColor(isSelected ? .accentColor : .primary)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(
                                            isSelected
                                                ? Color.accentColor.opacity(0.14)
                                                : Color.secondary.opacity(0.08)
                                        )
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(
                                            isSelected ? Color.accentColor.opacity(0.45) : Color.clear,
                                            lineWidth: 1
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
                                    .font(.caption.weight(.semibold))
                                Text("New Folder")
                                    .font(.subheadline)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .foregroundColor(.secondary)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(
                                        Color.secondary.opacity(0.35),
                                        style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                        .help("Add a new Supernote folder tab")
                    }
                    .padding(.vertical, 2)
                }

                if let activeNotebook = model.selectedNotebook {
                    notebookCard(activeNotebook)
                }
            }
        }
    }

    @ViewBuilder
    private func ocrProviderSettingsContent(showCustomInstruction: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker(
                "OCR provider",
                selection: Binding(
                    get: { model.selectedOCRProvider },
                    set: { model.selectedOCRProvider = $0 }
                )
            ) {
                ForEach(OCRProvider.allCases) { provider in
                    Text(provider.displayName).tag(provider)
                }
            }
            .pickerStyle(.menu)

            Divider()

            switch model.selectedOCRProvider {
            case .mistral:
                VStack(alignment: .leading, spacing: 12) {
                    providerExplanation([
                        "Cloud OCR.",
                        "Easiest setup if you already have a Mistral API key.",
                        "Sends note/PDF content to Mistral’s OCR API.",
                        "Good general quality.",
                        "API usage/costs may apply.",
                        "Requires MISTRAL_API_KEY."
                    ])

                    SecureField("Mistral API key", text: $model.mistralApiKey)
                        .textFieldStyle(.roundedBorder)

                    Button("Get a Mistral API key") {
                        model.openMistralApiKeyPage()
                    }

                    if showCustomInstruction {
                        customOCRInstructionEditor
                    }
                }

            case .gemini, .claude, .openai:
                cloudVLMProviderSettingsView(
                    for: model.selectedOCRProvider,
                    showCustomInstruction: showCustomInstruction
                )

            case .localOllama:
                VStack(alignment: .leading, spacing: 12) {
                    providerExplanation([
                        "Local OCR on this Mac using Ollama.",
                        "Requires Ollama running locally.",
                        "Requires model \(model.localOllamaModelName).",
                        "Does not send note pages to cloud APIs.",
                        "Heavier/slower than cloud OCR.",
                        "Good for private/local handwriting OCR."
                    ])

                    SettingField(title: "Ollama URL", text: $model.localOllamaURL)
                    localOllamaModelPickerField
                    SettingField(title: "Context size", text: $model.localOllamaNumCtx)
                    Toggle("Unload Ollama model after each note", isOn: $model.localOllamaUnloadAfterNote)
                    Text("Recommended for 16 GB Macs to free memory after each processed note. Disable for faster batch processing.")
                        .font(.footnote)
                        .foregroundColor(.secondary)

                    Text("Requires Ollama and:\nollama pull \(model.localOllamaModelName)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(.secondary)

                    localOCRActionButtons()
                }

            case .hybridMarkerOlmocr:
                VStack(alignment: .leading, spacing: 12) {
                    providerExplanation(
                        [
                            "Full local OCR + visual extraction on this Mac (100% private, zero cloud uploads).",
                            "Uses Ollama with automatic whitespace cropping, contrast boost, tall-page splitting, and local PDF text reference.",
                            "Extracts sketches and diagrams via Marker + Qwen3-VL fallback, or uses your exact manual regions from Sync Edit Mode.",
                            "Unloads Ollama automatically before Marker runs to stay comfortable on 16 GB Macs.",
                            "Requires Ollama and Marker (marker_single; an absolute path is recommended)."
                        ]
                    )

                    SettingField(title: "Ollama URL", text: $model.localOllamaURL)
                    localOllamaModelPickerField
                    SettingField(title: "Context size", text: $model.localOllamaNumCtx)
                    Toggle("Unload Ollama model after each note", isOn: $model.localOllamaUnloadAfterNote)
                    Text("Recommended for 16 GB Macs to free memory before Marker runs and after each processed note.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    SettingField(title: "Marker command", text: $model.hybridMarkerCommand)

                    Text("Requires Marker/marker_single. If Supsidian app or LaunchAgent cannot find marker_single, use an absolute path.")
                        .font(.footnote)
                        .foregroundColor(.secondary)

                    Text("Uses a low-memory Marker profile by default for 16 GB Macs. On pages configured in Sync Edit Mode, Marker is skipped automatically in favor of your manual regions.")
                        .font(.footnote)
                        .foregroundColor(.secondary)

                    Text("Also requires Ollama and:\nollama pull \(model.localOllamaModelName)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(.secondary)

                    Text("Marker is not installed silently. The Install Marker button creates a local project environment and installs Marker there. If the app cannot find marker_single, use an absolute path.")
                        .font(.footnote)
                        .foregroundColor(.secondary)

                    markerInstallationHelp()

                    Button("Install Marker") {
                        Task {
                            await model.installMarker()
                        }
                    }
                    .disabled(model.isRunningLocalOCRCommand)

                    localOCRActionButtons()
                }

            case .none:
                VStack(alignment: .leading, spacing: 12) {
                    providerExplanation([
                        "OCR disabled.",
                        "Converts each Supernote .note file into a PDF attachment.",
                        "Automatically creates a companion Markdown note with frontmatter and a ![[<Note>.pdf]] embed.",
                        "Preserves existing manually edited Markdown notes.",
                        "Does not require a Mistral API key, Ollama, or Marker."
                    ])
                }
            }
        }
    }

    private var localOllamaModelPickerField: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingField(title: "Ollama model", text: $model.localOllamaModel)

            HStack(spacing: 6) {
                Text("Quick select:")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Button("qwen3.5:9b (Recommended — 16 GB)") {
                    model.localOllamaModel = "qwen3.5:9b"
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("qwen3-vl:8b-instruct (Legacy 8B)") {
                    model.localOllamaModel = "qwen3-vl:8b-instruct"
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if model.isQwen3VLThinkingModelWarning {
                VStack(alignment: .leading, spacing: 6) {
                    Text("⚠️ '\(model.localOllamaModelName)' is a legacy thinking variant that can spend all output tokens in thinking mode and return empty pages. Use 'qwen3.5:9b' or 'qwen3-vl:8b-instruct' instead.")
                        .font(.footnote)
                        .foregroundColor(.orange)
                        .fixedSize(horizontal: false, vertical: true)

                    Button("Switch to qwen3.5:9b") {
                        model.localOllamaModel = "qwen3.5:9b"
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.08))
                .cornerRadius(8)
            }

            SettingField(title: "Fallback Ollama model (optional)", text: $model.localOllamaFallbackModel)

            HStack(spacing: 6) {
                Text("Fallback:")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Button("gemma4:12b (Messy cursive / loop fallback)") {
                    model.localOllamaFallbackModel = "gemma4:12b"
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if !model.localOllamaFallbackModelName.isEmpty {
                    Button("Off") {
                        model.localOllamaFallbackModel = ""
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            Text("Optional: if a dense page hits a repetition loop or token limit, Supsidian unloads the primary model and retries that page with the fallback model (think: false).")
                .font(.footnote)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var customOCRInstructionEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()

            Text("Custom OCR Instruction")
                .font(.headline)

            TextEditor(text: $model.customOcrInstruction)
                .font(.system(.body, design: .default))
                .frame(minHeight: 110)
                .padding(6)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.secondary.opacity(0.25))
                )

            Text("Leave empty for the default faithful OCR behavior. Bad instructions can reduce OCR quality.")
                .font(.footnote)
                .foregroundColor(.secondary)

            Text("Example: Preserve headings and bullet lists. Keep diagrams as images. Do not summarize. Keep the original wording as faithfully as possible.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    private func cloudApiKeyBinding(for provider: OCRProvider) -> Binding<String> {
        switch provider {
        case .gemini:
            return $model.geminiApiKey
        case .claude:
            return $model.anthropicApiKey
        case .openai:
            return $model.openaiApiKey
        case .mistral, .localOllama, .hybridMarkerOlmocr, .none:
            return $model.mistralApiKey
        }
    }

    @ViewBuilder
    private func cloudVLMProviderSettingsView(
        for provider: OCRProvider,
        showCustomInstruction: Bool
    ) -> some View {
        let keyBinding = cloudApiKeyBinding(for: provider)

        VStack(alignment: .leading, spacing: 12) {
            providerExplanation([
                "Cloud VLM OCR with high-accuracy handwriting recognition.",
                "Detects hand-drawn sketches and diagrams via bounding boxes and crops them locally with Pillow.",
                "Caches unchanged pages per provider and model so only modified pages are reprocessed.",
                "Sends rendered note page images to \(provider.displayName). API usage/costs may apply.",
                "Requires \(provider.apiKeyFieldLabel) (or environment variable \(provider.apiKeyEnvVarName))."
            ])

            VStack(alignment: .leading, spacing: 6) {
                Text(provider.apiKeyFieldLabel)
                    .font(.subheadline)
                    .fontWeight(.medium)

                HStack(spacing: 8) {
                    if model.showCloudApiKey {
                        TextField(provider.apiKeyFieldLabel, text: keyBinding)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                    } else {
                        SecureField(provider.apiKeyFieldLabel, text: keyBinding)
                            .textFieldStyle(.roundedBorder)
                    }

                    Button {
                        model.showCloudApiKey.toggle()
                    } label: {
                        Image(systemName: model.showCloudApiKey ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .help(model.showCloudApiKey ? "Hide API key" : "Show API key")
                }

                if model.hasCloudApiKeyFromEnvironmentOnly(for: provider) {
                    Text("Detected \(provider.apiKeyEnvVarName) in environment / .env. Leave empty to use it, or enter a key here to override.")
                        .font(.footnote)
                        .foregroundColor(.green)
                } else {
                    Text("Stored locally in config.json with restricted permissions (0600). Fallback: \(provider.apiKeyEnvVarName).")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Model Presets")
                    .font(.subheadline)
                    .fontWeight(.medium)

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(provider.cloudModelPresets) { preset in
                        let isSelected = model.effectiveCloudModel(for: provider) == preset.modelId
                        Button {
                            model.ocrModel = preset.modelId
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(isSelected ? .accentColor : .secondary)
                                Text(preset.modelId)
                                    .font(.system(.caption, design: .monospaced))
                                    .fontWeight(isSelected ? .semibold : .regular)
                                Spacer()
                                Text(preset.label)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(isSelected ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.06))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Text("Custom Model ID")
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .padding(.top, 4)

                TextField(
                    "Default: \(provider.defaultCloudModel)",
                    text: $model.ocrModel
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))

                Text("Leave empty to use the default model (\(provider.defaultCloudModel)), or enter any custom model ID.")
                    .font(.footnote)
                    .foregroundColor(.secondary)

                if !model.availableCloudModels.isEmpty {
                    Picker(
                        "Loaded API models",
                        selection: Binding(
                            get: { model.effectiveCloudModel(for: provider) },
                            set: { model.ocrModel = $0 }
                        )
                    ) {
                        ForEach(model.availableCloudModels, id: \.self) { modelId in
                            Text(modelId).tag(modelId)
                        }
                    }
                    .pickerStyle(.menu)
                }

                if !model.loadAvailableModelsMessage.isEmpty {
                    Text(model.loadAvailableModelsMessage)
                        .font(.footnote)
                        .foregroundColor(
                            model.loadAvailableModelsMessage.hasPrefix("✅")
                                ? .green
                                : (model.loadAvailableModelsMessage.hasPrefix("❌") ? .red : .secondary)
                        )
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Picker(
                    "Reasoning / Thinking effort",
                    selection: Binding(
                        get: { model.selectedOCRReasoningEffort },
                        set: { model.selectedOCRReasoningEffort = $0 }
                    )
                ) {
                    ForEach(OCRReasoningEffort.allCases) { effort in
                        Text(effort.displayName).tag(effort)
                    }
                }
                .pickerStyle(.menu)

                Text("Low keeps OCR fast and avoids unnecessary thinking tokens. Note: gpt-6.2-sol and gpt-6.2-astra automatically use at least Low.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            HStack(spacing: 10) {
                Button("Test Connection") {
                    Task {
                        await model.testCloudProviderConnection()
                    }
                }
                .disabled(model.isTestingCloudConnection || model.isLoadingAvailableModels)

                Button("Load Available Models") {
                    Task {
                        await model.loadAvailableCloudModels()
                    }
                }
                .disabled(model.isTestingCloudConnection || model.isLoadingAvailableModels)

                if model.isTestingCloudConnection || model.isLoadingAvailableModels {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if !model.cloudConnectionTestMessage.isEmpty {
                Text(model.cloudConnectionTestMessage)
                    .font(.footnote)
                    .foregroundColor(
                        model.cloudConnectionTestSucceeded == true
                            ? .green
                            : (model.cloudConnectionTestSucceeded == false ? .red : .secondary)
                    )
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.08))
                    .cornerRadius(8)
            }

            if showCustomInstruction {
                customOCRInstructionEditor
            }
        }
    }

    private func providerExplanation(_ lines: [String], color: Color = .secondary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines, id: \.self) { line in
                Text("• \(line)")
                    .font(.footnote)
                    .foregroundColor(color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func markerInstallationHelp() -> some View {
        DisclosureGroup("Marker installation help") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Marker is used only in Hybrid mode. It helps Supsidian extract layout, visuals, tables, and diagrams from the generated PDF.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Marker is not installed automatically yet because it needs a Python environment and can be sensitive to Python versions and PATH.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Recommended manual install for now:")
                    .font(.headline)

                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Open Terminal.")
                    Text("2. Go to your Supsidian project folder:")
                    commandSnippet("cd ~/supernote-obsidian-sync")
                    Text("3. If python3.12 is missing, install it first:")
                    commandSnippet("brew install python@3.12")
                    Text("4. Create a separate Marker Python environment:")
                    commandSnippet("/opt/homebrew/bin/python3.12 -m venv .venv-marker-ocr")
                    Text("5. Activate it:")
                    commandSnippet("source .venv-marker-ocr/bin/activate")
                    Text("6. Install Marker:")
                    commandSnippet("python -m pip install --upgrade pip\npython -m pip install marker-pdf")
                    Text("7. Use this marker command path in Supsidian:")
                    commandSnippet("~/supernote-obsidian-sync/.venv-marker-ocr/bin/marker_single")
                    Text("If this path does not work in the app, replace ~ with your full home folder path.")
                    Text("8. Then click “Check Local OCR Setup”.")
                }
                .font(.footnote)
                .foregroundColor(.secondary)

                Text("If Supsidian cannot find marker_single, an absolute path is safer than just marker_single. Marker is optional; Local Ollama (Manual Layout) and Sync Edit Mode work without Marker.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 8)
        }
    }

    private func commandSnippet(_ text: String) -> some View {
        Text(text)
            .font(.system(.caption, design: .monospaced))
            .foregroundColor(.secondary)
            .textSelection(.enabled)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
    }

    private func localOCRActionButtons() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button("Check Local OCR Setup") {
                    Task {
                        await model.checkLocalOCRDependencies()
                    }
                }
                .disabled(model.isRunningLocalOCRCommand)

                Button("Install Ollama model") {
                    Task {
                        await model.installOllamaModel()
                    }
                }
                .disabled(model.isRunningLocalOCRCommand)

                Button("Open Ollama Download") {
                    model.openOllamaDownloadPage()
                }
            }

            if model.isInstallingOllamaModel {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Downloading & installing Ollama model…")
                            .font(.footnote)
                            .foregroundColor(.secondary)

                        Spacer()

                        if let progress = model.ollamaInstallProgress {
                            Text("\(Int((progress * 100).rounded()))%")
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundColor(.secondary)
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
            } else if model.isRunningLocalOCRCommand {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)

                    Text("Working…")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }

            if !model.localOCRStatusMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(model.localOCRStatusMessage)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(.secondary)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
            }
        }
    }

    private var ocrTasksPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsCard(
                title: "OCR Provider",
                description: "Choose between cloud OCR and local OCR providers. Provider-specific settings are saved to config.json."
            ) {
                ocrProviderSettingsContent(showCustomInstruction: false)
            }

            SettingsCard(
                title: "Custom OCR Instructions",
                description: "Each tab defines an instruction prompt included in every OCR run, regardless of which OCR provider is selected. Save, load, edit, or toggle individual instruction tabs."
            ) {
                tabbedCustomOCRInstructionsSection
            }

            SettingsCard(
                title: "Annotated PDFs",
                description: "Sync Supernote-annotated PDF files (.pdf + .pdf.mark) into Obsidian and choose which pages and color mode to include."
            ) {
                VStack(alignment: .leading, spacing: 14) {
                    Picker(
                        "Pages to include",
                        selection: Binding(
                            get: { model.selectedAnnotatedPDFPagesMode },
                            set: { model.selectedAnnotatedPDFPagesMode = $0 }
                        )
                    ) {
                        ForEach(AnnotatedPDFPagesMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)

                    Picker(
                        "Color mode",
                        selection: Binding(
                            get: { model.selectedAnnotatedPDFColorMode },
                            set: { model.selectedAnnotatedPDFColorMode = $0 }
                        )
                    ) {
                        ForEach(AnnotatedPDFColorMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)

                    Text("When a PDF has a companion .pdf.mark file from Supernote, Supsidian composites your handwritten annotations onto the PDF, exports the selected pages in Color or Black & White, embeds the PDF attachment in Obsidian, and runs OCR on those pages.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder
    private var tabbedCustomOCRInstructionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.customOCRInstructions) { item in
                        let isSelected = model.selectedCustomOCRInstruction?.id == item.id
                        let tabTitle = item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "Unnamed Instruction"
                            : item.name

                        Button {
                            model.selectedInstructionID = item.id
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: item.enabled ? "checkmark.circle.fill" : "circle")
                                    .font(.caption)
                                    .foregroundColor(item.enabled ? (isSelected ? .accentColor : .green) : .secondary)
                                Text(tabTitle)
                                    .font(.subheadline)
                                    .fontWeight(isSelected ? .semibold : .regular)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .foregroundColor(isSelected ? .accentColor : .primary)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(
                                        isSelected
                                            ? Color.accentColor.opacity(0.14)
                                            : Color.secondary.opacity(0.08)
                                    )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(
                                        isSelected ? Color.accentColor.opacity(0.45) : Color.clear,
                                        lineWidth: 1
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        model.addCustomOCRInstruction()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.caption.weight(.semibold))
                            Text("New Instruction")
                                .font(.subheadline)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .foregroundColor(.secondary)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(
                                    Color.secondary.opacity(0.35),
                                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Add a new custom OCR instruction tab")

                    Button {
                        model.importCustomOCRInstruction()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "square.and.arrow.down")
                                .font(.caption)
                            Text("Load…")
                                .font(.subheadline)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .foregroundColor(.secondary)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color.secondary.opacity(0.08))
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Load a saved instruction file (.json or .txt)")
                }
                .padding(.vertical, 2)
            }

            if let activeItem = model.selectedCustomOCRInstruction {
                let activeID = activeItem.id

                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Toggle(
                            "Active (include in every OCR run)",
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
                                    _ = SafeCollectionHelper.setValue(
                                        newValue,
                                        for: activeID,
                                        in: &model.customOCRInstructions,
                                        keyPath: \.enabled
                                    )
                                }
                            )
                        )
                        .toggleStyle(.switch)

                        Spacer()

                        Button("Save…") {
                            if let current = model.customOCRInstructions.first(where: { $0.id == activeID }) {
                                model.exportCustomOCRInstruction(current)
                            }
                        }

                        Button("Remove") {
                            NSApp.keyWindow?.makeFirstResponder(nil)
                            if let current = model.customOCRInstructions.first(where: { $0.id == activeID }) {
                                model.removeCustomOCRInstruction(current)
                            }
                        }
                    }

                    Divider()

                    SettingField(
                        title: "Instruction name",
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
                        )
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Instruction prompt")
                            .font(.headline)

                        TextEditor(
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
                            )
                        )
                        .font(.system(.body, design: .default))
                        .frame(minHeight: 110)
                        .padding(6)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.secondary.opacity(0.25))
                        )
                    }

                    Text("All active instruction tabs are automatically included for every OCR method (Mistral, Gemini, Claude, OpenAI, Local Ollama, and Hybrid Marker).")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .id(activeID)
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
            } else {
                EmptyStateView(
                    icon: "text.badge.plus",
                    title: "No custom OCR instructions",
                    message: "Click + New Instruction or Load… to add an instruction tab."
                )
            }
        }
    }

    private var appVersionString: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"
        return "Version \(version) (Build \(build))"
    }

    private var advancedPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsCard(
                title: "Open Supsidian at login",
                description: "Supsidian will appear in the menu bar after login. Syncing still happens manually with Sync Now."
            ) {
                HStack {
                    Spacer()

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

            SettingsCard(
                title: "Advanced",
                description: "Optional safety settings for manual syncing."
            ) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("File stability wait")
                                .font(.headline)

                            Text("Wait a few seconds before processing files so Supernote Partner has time to finish syncing.")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer()

                        HStack(spacing: 8) {
                            TextField("10", text: $model.fileStabilityWaitSeconds)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 70)

                            Text("seconds")
                                .foregroundColor(.secondary)
                        }
                        .frame(width: 170, alignment: .trailing)
                    }

                    Divider()

                    Toggle(
                        "Open Supernote Partner before Sync All",
                        isOn: $model.openSupernotePartnerBeforeSync
                    )

                    Text("Used only for pulling cloud updates via Refresh or Sync All. Local edits (Save & Sync in Edit Studio, Sync Selected, and single-file syncs) always run immediately.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if model.openSupernotePartnerBeforeSync {
                        SettingField(
                            title: "Supernote Partner app name or path",
                            text: $model.supernotePartnerApp
                        )

                        HStack(alignment: .center) {
                            Text("Cloud pull delay")
                                .font(.headline)

                            Spacer()

                            HStack(spacing: 8) {
                                TextField("15", text: $model.supernotePartnerSyncDelaySeconds)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 70)

                                Text("seconds")
                                    .foregroundColor(.secondary)
                            }
                            .frame(width: 170, alignment: .trailing)
                        }
                    }

                    Divider()

                    Toggle(
                        "Require Obsidian to be running before syncing",
                        isOn: $model.openRequiresObsidianRunning
                    )

                    Text("Recommended: keep this enabled, so notes are only written while Obsidian is available.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var diagnosticsPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsCard(
                title: "Supsidian",
                description: appVersionString
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Supernote → Obsidian Sync")
                        .font(.headline)

                    Text("Menu bar app for syncing Supernote notes to Obsidian.")
                        .font(.footnote)
                        .foregroundColor(.secondary)

                    Text("Command-line tool: supernote-obsidian-sync")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            SettingsCard(
                title: "Diagnostics",
                description: "Run checks, open logs, and troubleshoot your setup."
            ) {
                HStack {
                    Button("Run Diagnose") {
                        if model.savedSettingsExist {
                                CommandRunner.shared.runAndShow(["--diagnose"], title: "Diagnostics")
                            } else {
                                model.statusMessage = "Save settings first to enable diagnostics."
                            }
                    }

                    Button("Open Settings Folder") {
                        CommandRunner.shared.runSilently(["--open-settings"], title: "Open Settings")
                    }

                    Button("Open Log File") {
                        CommandRunner.shared.runSilently(["--open-log"], title: "Open Log")
                    }
                }
            }
        }
    }

    // MARK: Components inside main view

    private func notebookCard(_ notebook: NotebookConfig) -> some View {
        guard let currentNotebook = model.notebooks.first(where: { $0.id == notebook.id }) else {
            return AnyView(EmptyView())
        }
        let activeID = currentNotebook.id

        return AnyView(
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(currentNotebook.name.isEmpty ? "Unnamed Folder" : currentNotebook.name)
                            .font(.title3)
                            .bold()

                        Text("Supernote folder → Obsidian folder")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Button("Remove") {
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        if let current = model.notebooks.first(where: { $0.id == activeID }) {
                            model.removeNotebook(current)
                        }
                    }
                }

                Divider()

                SettingField(
                    title: "Name",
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
                    )
                )

                SettingField(
                    title: "Supernote folder",
                    text: Binding(
                        get: {
                            SafeCollectionHelper.value(
                                for: activeID,
                                in: model.notebooks,
                                keyPath: \.source_dir,
                                default: ""
                            )
                        },
                        set: { newValue in
                            _ = SafeCollectionHelper.setValue(
                                newValue,
                                for: activeID,
                                in: &model.notebooks,
                                keyPath: \.source_dir
                            )
                        }
                    ),
                    buttonTitle: "Choose…",
                    action: {
                        if let current = model.notebooks.first(where: { $0.id == activeID }) {
                            model.chooseSupernoteFolder(for: current)
                        }
                    }
                )

                SettingField(
                    title: "Obsidian Markdown folder inside vault",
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
                    buttonTitle: "Choose…",
                    action: {
                        if let current = model.notebooks.first(where: { $0.id == activeID }) {
                            model.chooseObsidianFolder(for: current)
                        }
                    }
                )

                SettingField(
                    title: "Obsidian attachment folder inside vault",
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
                    buttonTitle: "Choose…",
                    action: {
                        if let current = model.notebooks.first(where: { $0.id == activeID }) {
                            model.chooseAttachmentFolder(for: current)
                        }
                    }
                )

                SettingField(
                    title: "State file",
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
                    )
                )
            }
            .id(activeID)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
        )
    }

    private var bottomBar: some View {
        HStack(alignment: .center, spacing: 12) {
            ScrollView {
                Text(model.statusMessage)
                    .font(.footnote)
                    .foregroundColor(model.statusMessage.hasPrefix("❌") ? .red : .secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(maxHeight: 70)

            Spacer()

            Button("Quit Settings") {


                SettingsWindowController.shared.close()


            }



            Button("Save Settings") {


                model.save()


            }


            .keyboardShortcut(.defaultAction)
        }
        .padding(12)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Reusable UI Components

// MARK: - Reusable UI Components

struct SettingsCard<Content: View>: View {
    let title: String
    let description: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.title3)
                    .bold()

                Text(description)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }
}

struct SettingField: View {
    let title: String
    @Binding var text: String
    var buttonTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)

            HStack {
                TextField("", text: $text)
                    .textFieldStyle(.roundedBorder)

                if let buttonTitle, let action {
                    Button(buttonTitle, action: action)
                }
            }
        }
    }
}

struct SetupStepRow: View {
    let step: SetupStep
    let done: Bool
    let isCurrent: Bool
    let action: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : (isCurrent ? "exclamationmark.circle.fill" : "circle"))
                .foregroundColor(done ? .green : (isCurrent ? .orange : .secondary))
                .font(.system(size: 16, weight: .semibold))

            VStack(alignment: .leading, spacing: 2) {
                Text(step.title)
                    .font(.headline)

                Text(done ? "Done" : (isCurrent ? "Needs attention" : "Waiting"))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            if !done {
                Button("Open", action: action)
            }
        }
        .padding(.vertical, 4)
    }
}

struct StatusRow: View {
    let title: String
    let ok: Bool
    let detail: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundColor(ok ? .green : .red)
                .font(.system(size: 15, weight: .semibold))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)

                Text(detail)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }

            Spacer()

            if let actionTitle, let action {
                Button(actionTitle, action: action)
            }
        }
    }
}

struct CommandInfoRow: View {
    let title: String
    let description: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.headline)

            Text(description)
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 4)
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 32))
                .foregroundColor(.secondary)

            Text(title)
                .font(.headline)

            Text(message)
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
    }
}

struct CodeBlock: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(.body, design: .monospaced))
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
    }
}

// MARK: - Window Controller

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private let model = SettingsViewModel()

    private init() {
        let view = SettingsShellView(model: model)
        let hostingView = NSHostingView(rootView: view)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 680),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        window.title = "Supsidian Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 820, height: 560)
        window.contentView = hostingView
        window.center()

        super.init(window: window)

        window.delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        model.reloadIfChanged()
        if model.selectedSection == .setup {
            model.selectedSection = .obsidianSettings
        }
        AppWindowLifecycleManager.shared.present(window)
    }

    func showSetup() {
        model.load()
        if model.setupReady {
            model.selectedSection = .obsidianSettings
            AppWindowLifecycleManager.shared.present(window)
        } else {
            OnboardingWizardWindowController.shared.show()
        }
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

nonisolated final class ProcessChunkCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var collectedData = Data()
    private let maxStoredBytes = 32_768
    private let recentWindowBytes = 2_048
    private let onOutputChunk: (@Sendable (String) -> Void)?

    nonisolated init(onOutputChunk: (@Sendable (String) -> Void)?) {
        self.onOutputChunk = onOutputChunk
    }

    nonisolated func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }

        let recentText: String
        lock.lock()
        collectedData.append(chunk)
        if collectedData.count > maxStoredBytes {
            collectedData.removeFirst(collectedData.count - maxStoredBytes)
        }
        let windowData = collectedData.suffix(recentWindowBytes)
        recentText = String(decoding: windowData, as: UTF8.self)
        lock.unlock()

        onOutputChunk?(recentText)
    }

    nonisolated func finish(remainingChunk: Data = Data()) -> String {
        let finalText: String
        var trailingWindowText: String?

        lock.lock()
        if !remainingChunk.isEmpty {
            collectedData.append(remainingChunk)
            if collectedData.count > maxStoredBytes {
                collectedData.removeFirst(collectedData.count - maxStoredBytes)
            }
            let windowData = collectedData.suffix(recentWindowBytes)
            trailingWindowText = String(decoding: windowData, as: UTF8.self)
        }
        finalText = String(decoding: collectedData, as: UTF8.self)
        lock.unlock()

        if let trailingWindowText {
            onOutputChunk?(trailingWindowText)
        }

        return finalText
    }
}
