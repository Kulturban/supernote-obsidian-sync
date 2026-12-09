import SwiftUI
import AppKit

// MARK: - Sync Edit Mode Studio (Phase 3)

struct SyncEditStudioView: View {
    @ObservedObject var viewModel: SyncEditViewModel
    let onClose: () -> Void
    let onSaveAndSync: (String, String?) -> Void

    @State private var isSidebarVisible = true
    @State private var zoomMode: SyncEditZoomMode = .fit
    @State private var selectedRegionID: String?
    @State private var showNoteNamePopover = false
    @State private var showFolderPopover = false

    private let canvasInsets = SyncEditCanvasInsets(
        leading: 36,
        trailing: 36,
        top: 24,
        bottom: 84
    )

    var body: some View {
        VStack(spacing: 0) {
            unifiedToolbar
            SettingsHairline()

            if !viewModel.activeOCRProvider.supportsSyncEditRegions {
                providerRegionsNoticeBar
                SettingsHairline()
            }

            if viewModel.isLoading {
                loadingState
            } else if !viewModel.errorMessage.isEmpty {
                errorState
            } else {
                HStack(spacing: 0) {
                    if isSidebarVisible {
                        studioSidebar
                        SettingsHairline()
                            .frame(width: DS.hairline)
                            .frame(maxHeight: .infinity)
                    }

                    studioWorkspace
                }
            }

            SettingsHairline()
            bottomActionBar
        }
        .frame(minWidth: 980, minHeight: 680)
        .onChange(of: viewModel.notePath) { _, _ in
            zoomMode = .fit
            selectedRegionID = nil
            showNoteNamePopover = false
            showFolderPopover = false
        }
        .onChange(of: viewModel.selectedPageNumber) { _, _ in
            selectedRegionID = nil
        }
    }

    // MARK: - Unified Toolbar

    private var unifiedToolbar: some View {
        HStack(spacing: DS.Spacing.xs) {
            // Reserve space on the left for native window traffic lights
            Spacer()
                .frame(width: 72)

            StudioToolbarIconButton(
                systemName: "sidebar.left",
                helpText: isSidebarVisible ? "Hide Pages Sidebar" : "Show Pages Sidebar",
                isActive: isSidebarVisible
            ) {
                withAnimation(.easeInOut(duration: 0.16)) {
                    isSidebarVisible.toggle()
                }
            }

            Rectangle()
                .fill(Color(nsColor: .separatorColor).opacity(0.65))
                .frame(width: DS.hairline, height: 18)
                .padding(.horizontal, 2)

            // Clickable Destination Filename Metadata Control
            Button {
                showNoteNamePopover.toggle()
            } label: {
                StudioMetadataChip(
                    systemName: "doc.text",
                    text: viewModel.effectiveNoteFileName,
                    isCustomized: viewModel.isNoteNameCustomized
                )
            }
            .buttonStyle(.plain)
            .help("Edit output Markdown filename")
            .popover(isPresented: $showNoteNamePopover, arrowEdge: .bottom) {
                noteNameEditorPopover
            }

            Text("/")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.tertiary)

            // Clickable Destination Folder Metadata Control
            Button {
                showFolderPopover.toggle()
            } label: {
                StudioMetadataChip(
                    systemName: "folder",
                    text: viewModel.effectiveFolderDisplayName,
                    isCustomized: viewModel.isObsidianFolderCustomized
                )
            }
            .buttonStyle(.plain)
            .help(viewModel.effectiveFolderFullPathTooltip)
            .popover(isPresented: $showFolderPopover, arrowEdge: .bottom) {
                folderEditorPopover
            }

            Spacer(minLength: DS.Spacing.sm)

            zoomControlBar
        }
        .padding(.trailing, 14)
        .frame(height: 48)
        .background(
            VisualEffectBackground(material: .headerView, blendingMode: .withinWindow)
                .ignoresSafeArea(edges: .top)
        )
    }

    private var providerRegionsNoticeBar: some View {
        let message: String = {
            switch viewModel.activeOCRProvider {
            case .mistral:
                return "Mistral OCR processes the full PDF and ignores Image / Ignore regions. Output filename and destination folder overrides still apply."
            case .none:
                return "PDF Embed Only mode skips OCR and ignores Image / Ignore regions. Output filename and destination folder overrides still apply."
            default:
                return ""
            }
        }()

        return HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.orange)

            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(.primary)
                .lineLimit(2)

            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.08))
    }

    private var zoomControlBar: some View {
        HStack(spacing: 0) {
            Button {
                zoomMode = zoomMode.zoomedOut()
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 26, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(!zoomMode.canZoomOut)
            .keyboardShortcut("-", modifiers: .command)
            .help("Zoom Out (⌘-)")

            Rectangle()
                .fill(Color(nsColor: .separatorColor).opacity(0.55))
                .frame(width: DS.hairline, height: 14)

            Button {
                zoomMode = .fit
            } label: {
                Text(zoomMode.displayLabel)
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .frame(minWidth: 44)
                    .frame(height: 24)
                    .padding(.horizontal, 4)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("0", modifiers: .command)
            .help("Fit to Window (⌘0)")

            Rectangle()
                .fill(Color(nsColor: .separatorColor).opacity(0.55))
                .frame(width: DS.hairline, height: 14)

            Button {
                zoomMode = zoomMode.zoomedIn()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 26, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(!zoomMode.canZoomIn)
            .keyboardShortcut("=", modifiers: .command)
            .help("Zoom In (⌘+)")
        }
        .foregroundStyle(.primary)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: DS.hairline)
        )
    }

    private var noteNameEditorPopover: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Text("Output Note Filename")
                .font(.system(size: 12.5, weight: .semibold))

            HStack(spacing: 6) {
                TextField(
                    viewModel.defaultNoteName.isEmpty ? "Note title" : viewModel.defaultNoteName,
                    text: Binding(
                        get: { viewModel.customNoteName },
                        set: { newValue in
                            viewModel.customNoteName = newValue
                            viewModel.scheduleAutoSave(immediate: false)
                        }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)

                Text(".md")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            HStack {
                if !viewModel.defaultNoteName.isEmpty {
                    Text("Default: \(viewModel.defaultNoteName).md")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                if viewModel.isNoteNameCustomized {
                    Button("Reset Name") {
                        viewModel.resetNoteNameToDefault()
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(14)
        .frame(width: 310)
    }

    private var folderEditorPopover: some View {
        let trimmedInput = viewModel.customObsidianFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedWithinVault: String? = {
            guard let vaultURL = viewModel.configuredVaultURL else { return "" }
            return VaultPathResolver.normalizeFolderWithinVault(
                rawFolder: trimmedInput.isEmpty ? viewModel.defaultObsidianFolder : trimmedInput,
                vaultRoot: vaultURL
            )
        }()
        let liveError: String? = {
            if !viewModel.destinationValidationError.isEmpty {
                return viewModel.destinationValidationError
            }
            if !trimmedInput.isEmpty && normalizedWithinVault == nil {
                return "Destination folder must stay inside '\(viewModel.configuredVaultName)'."
            }
            return nil
        }()

        return VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Text("Folder inside \(viewModel.configuredVaultName)")
                .font(.system(size: 12.5, weight: .semibold))

            HStack(spacing: 8) {
                TextField(
                    viewModel.defaultObsidianFolder.isEmpty ? "Vault root" : viewModel.defaultObsidianFolder,
                    text: Binding(
                        get: { viewModel.customObsidianFolder },
                        set: { newValue in
                            viewModel.customObsidianFolder = newValue
                            viewModel.destinationValidationError = ""
                            viewModel.scheduleAutoSave(immediate: false)
                        }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    if liveError == nil {
                        showFolderPopover = false
                    }
                }

                Button("Choose…") {
                    showFolderPopover = false
                    DispatchQueue.main.async {
                        viewModel.chooseObsidianDestinationFolder(
                            anchorWindow: SyncEditWindowController.shared.window
                        )
                    }
                }
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
            }

            if let liveError {
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                        .padding(.top, 1)
                    Text(liveError)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if let vaultURL = viewModel.configuredVaultURL,
                      let normalized = normalizedWithinVault,
                      let resolvedTarget = VaultPathResolver.resolveTargetDirectory(
                          folder: normalized,
                          defaultVaultDir: vaultURL.path
                      ) {
                Text("Target: \(resolvedTarget.path)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }

            HStack {
                Text(
                    viewModel.defaultObsidianFolder.isEmpty || viewModel.defaultObsidianFolder == "."
                        ? "Default: Vault Root"
                        : "Default: \(viewModel.defaultObsidianFolder)"
                )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

                Spacer()

                if viewModel.isObsidianFolderCustomized {
                    Button("Reset Folder") {
                        viewModel.resetObsidianFolderToDefault()
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(14)
        .frame(width: 360)
    }

    // MARK: - Left Sidebar (Pages & Regions)

    private var studioSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Pages section
            HStack {
                Text("Pages")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                StudioCountPill(count: viewModel.pages.count)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 2) {
                    ForEach(viewModel.pages) { page in
                        StudioPageRow(
                            pageNumber: page.page_number,
                            regionCount: page.regions.count,
                            isSelected: page.page_number == viewModel.selectedPageNumber
                        ) {
                            viewModel.selectedPageNumber = page.page_number
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
            .frame(minHeight: 150, maxHeight: 280)

            SettingsHairline()

            // Current Page Regions section
            HStack {
                Text("Regions · Page \(viewModel.selectedPageNumber)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                if let count = viewModel.currentPage?.regions.count, count > 0 {
                    StudioCountPill(count: count)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            if let currentPage = viewModel.currentPage, !currentPage.regions.isEmpty {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 6) {
                        ForEach(Array(currentPage.regions.enumerated()), id: \.element.id) { index, region in
                            StudioSidebarRegionCard(
                                index: index + 1,
                                region: region,
                                isSelected: selectedRegionID == region.id,
                                onSelect: {
                                    selectedRegionID = region.id
                                },
                                onUpdateCaption: { newCaption in
                                    viewModel.updateRegionCaption(
                                        onPage: currentPage.page_number,
                                        regionID: region.id,
                                        caption: newCaption
                                    )
                                },
                                onUpdateHeadingLevel: { newLevel in
                                    viewModel.updateRegionHeadingLevel(
                                        onPage: currentPage.page_number,
                                        regionID: region.id,
                                        level: newLevel
                                    )
                                },
                                onRemove: {
                                    if selectedRegionID == region.id {
                                        selectedRegionID = nil
                                    }
                                    viewModel.removeRegion(
                                        onPage: currentPage.page_number,
                                        regionID: region.id
                                    )
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 12)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No regions marked on this page.")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)

                    Text("The full page will be processed with OCR. Drag on the sheet to mark an Image, Ignore, or Heading region.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                Spacer()
            }
        }
        .frame(width: 228)
        .frame(maxHeight: .infinity)
        .background(
            VisualEffectBackground(material: .sidebar, blendingMode: .behindWindow)
        )
    }

    // MARK: - Studio Workspace (Elevated Paper Canvas + Floating Tool Capsule)

    private var studioWorkspace: some View {
        ZStack(alignment: .bottom) {
            Color(nsColor: .underPageBackgroundColor)

            if let currentPage = viewModel.currentPage {
                GeometryReader { geo in
                    let imageSize = CGSize(
                        width: max(1, CGFloat(currentPage.width)),
                        height: max(1, CGFloat(currentPage.height))
                    )
                    let displaySize = SyncEditCoordinateMapper.displaySize(
                        imageSize: imageSize,
                        viewportSize: geo.size,
                        insets: canvasInsets,
                        zoomMode: zoomMode
                    )
                    let canvasSize = SyncEditCoordinateMapper.canvasSize(for: displaySize)

                    ScrollView([.horizontal, .vertical], showsIndicators: true) {
                        ZStack {
                            SyncEditStudioCanvasView(
                                page: currentPage,
                                displaySize: displaySize,
                                activeTool: viewModel.activeTool,
                                selectedRegionID: $selectedRegionID,
                                onAddRegion: { box in
                                    viewModel.addRegion(onPage: currentPage.page_number, box2D: box)
                                    selectedRegionID = viewModel.currentPage?.regions.last?.id
                                },
                                onUpdateRegion: { regionID, box in
                                    viewModel.updateRegion(
                                        onPage: currentPage.page_number,
                                        regionID: regionID,
                                        box2D: box
                                    )
                                },
                                onRemoveRegion: { regionID in
                                    if selectedRegionID == regionID {
                                        selectedRegionID = nil
                                    }
                                    viewModel.removeRegion(onPage: currentPage.page_number, regionID: regionID)
                                }
                            )
                            .frame(width: canvasSize.width, height: canvasSize.height)
                        }
                        .padding(.leading, canvasInsets.leading)
                        .padding(.trailing, canvasInsets.trailing)
                        .padding(.top, canvasInsets.top)
                        .padding(.bottom, canvasInsets.bottom)
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .center)
                    }
                }

                floatingToolCapsule(for: currentPage)
                    .padding(.bottom, 16)
            } else {
                Text("No pages available")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func floatingToolCapsule(for currentPage: SyncEditPreviewPage) -> some View {
        let selectedHeadingRegion = currentPage.regions.first {
            $0.id == selectedRegionID && $0.kind == .heading
        }
        let showHeadingLevels = viewModel.activeTool == .heading || selectedHeadingRegion != nil
        let displayedHeadingLevel = selectedHeadingRegion?.effectiveHeadingLevel ?? viewModel.activeHeadingLevel

        return FloatingToolCapsuleContainer {
            HStack(spacing: 4) {
                ForEach(SyncEditRegionKind.allCases) { kind in
                    FloatingToolModeButton(
                        kind: kind,
                        isSelected: viewModel.activeTool == kind
                    ) {
                        viewModel.activeTool = kind
                    }
                }

                if showHeadingLevels {
                    HStack(spacing: 2) {
                        ForEach(1...4, id: \.self) { level in
                            let isLevelSelected = displayedHeadingLevel == level
                            Button {
                                viewModel.activeHeadingLevel = level
                                if let headingRegion = selectedHeadingRegion {
                                    viewModel.updateRegionHeadingLevel(
                                        onPage: currentPage.page_number,
                                        regionID: headingRegion.id,
                                        level: level
                                    )
                                }
                            } label: {
                                Text("H\(level)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(isLevelSelected ? .white : .secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(isLevelSelected ? Color.purple : Color.primary.opacity(0.06))
                                    )
                            }
                            .buttonStyle(.plain)
                            .fixedSize()
                            .help("Markdown Heading Level \(level) (\(String(repeating: "#", count: level)))")
                        }
                    }
                    .padding(.leading, 2)
                }

                Rectangle()
                    .fill(Color(nsColor: .separatorColor).opacity(0.65))
                    .frame(width: DS.hairline, height: 18)
                    .padding(.horizontal, 4)

                FloatingToolUtilityButton(
                    title: "Undo",
                    systemImage: "arrow.uturn.backward",
                    isDisabled: currentPage.regions.isEmpty,
                    helpText: "Undo last region on page (⌘Z)"
                ) {
                    viewModel.undoLastRegionOnCurrentPage()
                }
                .keyboardShortcut("z", modifiers: [.command])

                FloatingToolUtilityButton(
                    title: "Clear",
                    systemImage: "trash",
                    isDisabled: currentPage.regions.isEmpty,
                    helpText: "Remove all regions on this page"
                ) {
                    selectedRegionID = nil
                    viewModel.clearCurrentPageRegions()
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
        }
    }

    // MARK: - Loading & Error States

    private var loadingState: some View {
        VStack(spacing: DS.Spacing.sm) {
            ProgressView()
                .controlSize(.regular)
            Text(viewModel.statusMessage.isEmpty ? "Preparing page preview…" : viewModel.statusMessage)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private var errorState: some View {
        VStack(spacing: DS.Spacing.sm) {
            Image(systemName: "xmark.octagon.fill")
                .font(.system(size: 28))
                .foregroundStyle(.red)

            Text("Failed to open Sync Edit Mode")
                .font(.system(size: 15, weight: .semibold))

            ScrollView {
                Text(viewModel.errorMessage)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(DS.Spacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: 640, maxHeight: 220)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: DS.hairline)
            )
        }
        .padding(DS.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    // MARK: - Bottom Action Bar

    private var bottomActionBar: some View {
        HStack(spacing: DS.Spacing.sm) {
            if let currentPage = viewModel.currentPage {
                HStack(spacing: 6) {
                    Button {
                        if let idx = viewModel.currentPageIndex, idx > 0 {
                            viewModel.selectedPageNumber = viewModel.pages[idx - 1].page_number
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 24, height: 22)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .keyboardShortcut(.leftArrow, modifiers: [.option])
                    .disabled((viewModel.currentPageIndex ?? 0) <= 0)
                    .help("Previous Page (⌥←)")

                    Text("Page \(currentPage.page_number) of \(viewModel.pages.count)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .frame(minWidth: 78, alignment: .center)

                    Button {
                        if let idx = viewModel.currentPageIndex, idx + 1 < viewModel.pages.count {
                            viewModel.selectedPageNumber = viewModel.pages[idx + 1].page_number
                        }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 24, height: 22)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .keyboardShortcut(.rightArrow, modifiers: [.option])
                    .disabled((viewModel.currentPageIndex ?? 0) + 1 >= viewModel.pages.count)
                    .help("Next Page (⌥→)")
                }
            }

            Spacer()

            HStack(spacing: DS.Spacing.xs) {
                if case .saved = viewModel.autoSaveStatus {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.green)
                        Text("Saved")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .transition(.opacity)
                } else if case .saving = viewModel.autoSaveStatus {
                    Text("Saving…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.tertiary)
                }

                let total = viewModel.totalRegionCount
                Text(total == 0 ? "No regions marked" : "\(total) \(total == 1 ? "region" : "regions") marked")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(Color.primary.opacity(0.06))
                    )
            }

            Button("Cancel") {
                viewModel.cancelSessionAndRestoreDiskState()
                onClose()
            }
            .controlSize(.regular)

            Button("Save & Close") {
                if viewModel.saveAndFlush() {
                    onClose()
                } else if !viewModel.destinationValidationError.isEmpty {
                    showFolderPopover = true
                }
            }
            .controlSize(.regular)
            .disabled(viewModel.isLoading || viewModel.pages.isEmpty)

            Button {
                if viewModel.saveAndFlush() {
                    let targetPath = viewModel.notePath
                    let targetFolder = viewModel.folderName.isEmpty ? nil : viewModel.folderName
                    onClose()
                    onSaveAndSync(targetPath, targetFolder)
                } else if !viewModel.destinationValidationError.isEmpty {
                    showFolderPopover = true
                }
            } label: {
                Text("Save & Sync")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(viewModel.isLoading || viewModel.pages.isEmpty)
            .help("Save regions and sync note now (⌘↩)")
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Interactive Paper Canvas

private enum StudioDragInteraction {
    case creatingNew(start: CGPoint, current: CGPoint)
    case resizing(regionID: String, handle: SyncEditResizeHandle, initialBox: [Int])
    case moving(regionID: String, initialBox: [Int])
}

private struct SyncEditStudioCanvasView: View {
    @Environment(\.colorScheme) private var colorScheme

    let page: SyncEditPreviewPage
    let displaySize: CGSize
    let activeTool: SyncEditRegionKind
    @Binding var selectedRegionID: String?
    let onAddRegion: ([Int]) -> Void
    let onUpdateRegion: (String, [Int]) -> Void
    let onRemoveRegion: (String) -> Void

    @State private var loadedImage: NSImage?
    @State private var loadedImagePath: String = ""
    @State private var interaction: StudioDragInteraction?
    @State private var hoveredRegionID: String?

    var body: some View {
        let pageRect = SyncEditCoordinateMapper.pageRect(for: displaySize)

        ZStack(alignment: .topLeading) {
            if let nsImage = loadedImage {
                // Elevated paper sheet
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: pageRect.width, height: pageRect.height)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .strokeBorder(Color.primary.opacity(colorScheme == .light ? 0.14 : 0.22), lineWidth: DS.hairline)
                    )
                    .shadow(
                        color: .black.opacity(colorScheme == .light ? 0.14 : 0.46),
                        radius: 16,
                        x: 0,
                        y: 6
                    )
                    .shadow(
                        color: .black.opacity(colorScheme == .light ? 0.06 : 0.24),
                        radius: 2,
                        x: 0,
                        y: 1
                    )
                    .position(x: pageRect.midX, y: pageRect.midY)

                // Regions overlay
                ForEach(Array(page.regions.enumerated()), id: \.element.id) { index, region in
                    let rect = SyncEditCoordinateMapper.denormalizeBox(region.box_2d, in: pageRect)
                    let isSelected = selectedRegionID == region.id
                    let isHovered = hoveredRegionID == region.id

                    StudioRegionOverlay(
                        index: index + 1,
                        region: region,
                        rect: rect,
                        isSelected: isSelected,
                        isHovered: isHovered,
                        onHoverChanged: { inside in
                            if inside {
                                hoveredRegionID = region.id
                            } else if hoveredRegionID == region.id {
                                hoveredRegionID = nil
                            }
                        },
                        onRemove: {
                            onRemoveRegion(region.id)
                        }
                    )
                }

                // Active new-region rubberband
                if case let .creatingNew(start, current) = interaction {
                    let clampedStart = SyncEditCoordinateMapper.clampPoint(start, to: pageRect)
                    let clampedCurrent = SyncEditCoordinateMapper.clampPoint(current, to: pageRect)
                    let activeRect = CGRect(
                        x: min(clampedStart.x, clampedCurrent.x),
                        y: min(clampedStart.y, clampedCurrent.y),
                        width: abs(clampedCurrent.x - clampedStart.x),
                        height: abs(clampedCurrent.y - clampedStart.y)
                    )

                    Rectangle()
                        .fill(activeTool.color.opacity(0.18))
                        .overlay(
                            Rectangle()
                                .strokeBorder(
                                    activeTool.color,
                                    style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])
                                )
                        )
                        .frame(width: activeRect.width, height: activeRect.height)
                        .position(x: activeRect.midX, y: activeRect.midY)
                        .allowsHitTesting(false)
                }
            } else {
                VStack(spacing: DS.Spacing.xs) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 24))
                        .foregroundStyle(.orange)
                    Text("Could not load preview image at \(page.image_path)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(width: pageRect.width, height: pageRect.height)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .position(x: pageRect.midX, y: pageRect.midY)
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .local)
                .onChanged { value in
                    guard pageRect.width > 10, pageRect.height > 10 else { return }

                    if interaction == nil {
                        if let hit = Self.hitTestHandle(
                            at: value.startLocation,
                            regions: page.regions,
                            pageRect: pageRect
                        ) {
                            selectedRegionID = hit.region.id
                            interaction = .resizing(
                                regionID: hit.region.id,
                                handle: hit.handle,
                                initialBox: hit.region.box_2d
                            )
                        } else if let hitRegion = Self.hitTestRegionBody(
                            at: value.startLocation,
                            regions: page.regions,
                            pageRect: pageRect
                        ) {
                            selectedRegionID = hitRegion.id
                            interaction = .moving(
                                regionID: hitRegion.id,
                                initialBox: hitRegion.box_2d
                            )
                        } else {
                            selectedRegionID = nil
                            interaction = .creatingNew(start: value.startLocation, current: value.location)
                        }
                    }

                    switch interaction {
                    case .creatingNew(let start, _):
                        interaction = .creatingNew(start: start, current: value.location)

                    case .resizing(let regionID, let handle, let initialBox):
                        let updatedBox = SyncEditCoordinateMapper.resizedBox(
                            initialBox: initialBox,
                            handle: handle,
                            translation: value.translation,
                            in: pageRect
                        )
                        onUpdateRegion(regionID, updatedBox)

                    case .moving(let regionID, let initialBox):
                        let updatedBox = SyncEditCoordinateMapper.movedBox(
                            initialBox: initialBox,
                            translation: value.translation,
                            in: pageRect
                        )
                        onUpdateRegion(regionID, updatedBox)

                    case .none:
                        break
                    }
                }
                .onEnded { value in
                    defer {
                        interaction = nil
                    }
                    guard pageRect.width > 10, pageRect.height > 10 else { return }

                    if case .creatingNew(let startRaw, _) = interaction,
                       let box = SyncEditCoordinateMapper.normalizeRect(
                           start: startRaw,
                           end: value.location,
                           in: pageRect
                       ) {
                        onAddRegion(box)
                    }
                }
        )
        .onAppear {
            loadPageImageIfNeeded(path: page.image_path)
        }
        .onChange(of: page.image_path) { _, newPath in
            loadPageImageIfNeeded(path: newPath)
        }
    }

    private func loadPageImageIfNeeded(path: String) {
        guard loadedImagePath != path || loadedImage == nil else { return }
        loadedImagePath = path
        loadedImage = NSImage(contentsOfFile: path)
    }

    private static func hitTestHandle(
        at point: CGPoint,
        regions: [SyncEditRegionItem],
        pageRect: CGRect
    ) -> (region: SyncEditRegionItem, handle: SyncEditResizeHandle)? {
        let hitRadius: CGFloat = 13
        for region in regions.reversed() {
            let rect = SyncEditCoordinateMapper.denormalizeBox(region.box_2d, in: pageRect)
            for handle in SyncEditResizeHandle.allCases {
                let hp = handle.point(in: rect)
                if hypot(point.x - hp.x, point.y - hp.y) <= hitRadius {
                    return (region, handle)
                }
            }
        }
        return nil
    }

    private static func hitTestRegionBody(
        at point: CGPoint,
        regions: [SyncEditRegionItem],
        pageRect: CGRect
    ) -> SyncEditRegionItem? {
        for region in regions.reversed() {
            let rect = SyncEditCoordinateMapper.denormalizeBox(region.box_2d, in: pageRect)
            // Keep top-left numbering + close pill independently clickable
            let pillExclusion = CGRect(
                x: rect.minX,
                y: rect.minY,
                width: min(rect.width, 118),
                height: min(rect.height, 28)
            )
            if rect.contains(point) && !pillExclusion.contains(point) {
                return region
            }
        }
        return nil
    }
}

private struct StudioRegionOverlay: View {
    let index: Int
    let region: SyncEditRegionItem
    let rect: CGRect
    let isSelected: Bool
    let isHovered: Bool
    let onHoverChanged: (Bool) -> Void
    let onRemove: () -> Void

    private var showHandlesAndClose: Bool {
        isSelected || isHovered
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(region.kind.color.opacity(isSelected ? 0.20 : 0.12))
                    .overlay(
                        Rectangle()
                            .strokeBorder(region.kind.color, lineWidth: isSelected ? 2.0 : 1.5)
                    )

                HStack(spacing: 4) {
                    Image(systemName: region.kind.systemImage)
                        .font(.system(size: 9.5, weight: .bold))

                    Text("#\(index) \(region.badgeLabel)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)

                    if showHandlesAndClose {
                        Button(action: onRemove) {
                            Image(systemName: "xmark")
                                .font(.system(size: 8.5, weight: .bold))
                                .frame(width: 14, height: 14)
                                .background(Circle().fill(Color.white.opacity(0.24)))
                        }
                        .buttonStyle(.plain)
                        .help("Delete this region")
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    Capsule(style: .continuous)
                        .fill(region.kind.color.opacity(0.92))
                )
                .fixedSize()
                .offset(x: 5, y: 5)
            }
            .frame(width: max(12, rect.width), height: max(12, rect.height))
            .position(x: rect.midX, y: rect.midY)
            .onHover { onHoverChanged($0) }

            if showHandlesAndClose {
                ForEach(SyncEditResizeHandle.allCases, id: \.self) { handle in
                    let pt = handle.point(in: rect)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 9, height: 9)
                        .overlay(
                            Circle()
                                .stroke(region.kind.color, lineWidth: 1.5)
                        )
                        .shadow(color: .black.opacity(0.24), radius: 1.2, x: 0, y: 0.5)
                        .position(x: pt.x, y: pt.y)
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

// MARK: - Studio Chrome Components

private struct FloatingToolCapsuleContainer<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder let content: Content

    var body: some View {
        content
            .background(
                ZStack {
                    Capsule(style: .continuous)
                        .fill(.regularMaterial)
                    Capsule(style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor).opacity(colorScheme == .light ? 0.45 : 0.28))
                }
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.70), lineWidth: DS.hairline)
            )
            .shadow(
                color: .black.opacity(colorScheme == .light ? 0.12 : 0.38),
                radius: 12,
                x: 0,
                y: 4
            )
    }
}

private struct FloatingToolModeButton: View {
    let kind: SyncEditRegionKind
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: kind.systemImage)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(kind.capsuleLabel)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? .white : .primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .fixedSize()
            .background(
                Capsule(style: .continuous)
                    .fill(
                        isSelected
                            ? kind.color
                            : (isHovered ? Color.primary.opacity(0.08) : Color.clear)
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct FloatingToolUtilityButton: View {
    let title: String
    let systemImage: String
    let isDisabled: Bool
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isDisabled ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .fixedSize()
            .background(
                Capsule(style: .continuous)
                    .fill(isHovered && !isDisabled ? Color.primary.opacity(0.09) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

private struct StudioToolbarIconButton: View {
    let systemName: String
    let helpText: String
    var isActive: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isActive ? Color.primary : Color.secondary)
                .frame(width: 28, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .fill(isHovered ? Color.primary.opacity(0.08) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

private struct StudioMetadataChip: View {
    let systemName: String
    let text: String
    let isCustomized: Bool

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: systemName)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)

            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)

            if isCustomized {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 5, height: 5)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.08) : Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(isHovered ? 0.7 : 0.45), lineWidth: DS.hairline)
        )
        .onHover { isHovered = $0 }
    }
}

private struct StudioCountPill: View {
    let count: Int

    var body: some View {
        Text("\(count)")
            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
            .foregroundStyle(.primary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(0.09))
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: DS.hairline)
            )
    }
}

private struct StudioPageRow: View {
    let pageNumber: Int
    let regionCount: Int
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "doc.plaintext")
                    .font(.system(size: 11.5))
                    .foregroundStyle(isSelected ? .primary : .secondary)

                Text("Page \(pageNumber)")
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)

                Spacer()

                if regionCount > 0 {
                    StudioCountPill(count: regionCount)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.primary.opacity(0.09)
                            : (isHovered ? Color.primary.opacity(0.05) : Color.clear)
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct StudioSidebarRegionCard: View {
    let index: Int
    let region: SyncEditRegionItem
    let isSelected: Bool
    let onSelect: () -> Void
    let onUpdateCaption: (String) -> Void
    let onUpdateHeadingLevel: (Int) -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: region.kind.systemImage)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(region.kind.color)

                Text("#\(index) \(region.badgeLabel)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)

                Spacer()

                Button(action: onRemove) {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Delete region")
            }
            .contentShape(Rectangle())
            .onTapGesture {
                onSelect()
            }

            if region.kind == .image {
                TextField(
                    "Optional caption…",
                    text: Binding(
                        get: { region.caption ?? "" },
                        set: { onUpdateCaption($0) }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5))
            } else if region.kind == .heading {
                HStack(spacing: 4) {
                    ForEach(1...4, id: \.self) { level in
                        let selected = region.effectiveHeadingLevel == level
                        Button {
                            onUpdateHeadingLevel(level)
                        } label: {
                            Text("H\(level)")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(selected ? .white : .secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                        .fill(selected ? Color.purple : Color.primary.opacity(0.06))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .fill(isSelected ? region.kind.color.opacity(0.10) : Color(nsColor: .controlBackgroundColor).opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(
                    isSelected ? region.kind.color.opacity(0.55) : Color(nsColor: .separatorColor).opacity(0.55),
                    lineWidth: isSelected ? 1.0 : DS.hairline
                )
        )
    }
}
