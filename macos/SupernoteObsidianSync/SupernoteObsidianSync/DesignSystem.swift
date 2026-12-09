import SwiftUI
import AppKit

// MARK: - Design Tokens

enum DS {
    enum Spacing {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 8
        static let sm: CGFloat = 12
        static let md: CGFloat = 16
        static let lg: CGFloat = 20
        static let xl: CGFloat = 24
        static let section: CGFloat = 26
    }

    enum Radius {
        static let sm: CGFloat = 6
        static let md: CGFloat = 8
        static let lg: CGFloat = 10
        static let xl: CGFloat = 12
    }

    enum Surface {
        static func settingsCanvas(_ colorScheme: ColorScheme) -> Color {
            if colorScheme == .dark {
                return Color(nsColor: .windowBackgroundColor)
            }
            return Color(red: 0.956, green: 0.961, blue: 0.969)
        }

        static func cardBackground(_ colorScheme: ColorScheme) -> Color {
            if colorScheme == .dark {
                return Color.white.opacity(0.055)
            }
            return Color(nsColor: .controlBackgroundColor)
        }

        static func cardBorder(_ colorScheme: ColorScheme) -> Color {
            if colorScheme == .dark {
                return Color.white.opacity(0.12)
            }
            return Color.primary.opacity(0.10)
        }
    }

    static let hairline: CGFloat = 0.5
}

// MARK: - Vibrancy & Hairlines

struct VisualEffectBackground: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    var state: NSVisualEffectView.State = .followsWindowActiveState

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

struct SettingsHairline: View {
    var leadingInset: CGFloat = 0

    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor).opacity(0.42))
            .frame(height: DS.hairline)
            .padding(.leading, leadingInset)
    }
}

// MARK: - Inset Grouped Settings Containers

struct SettingsGroup<Content: View, HeaderTrailing: View>: View {
    @Environment(\.colorScheme) private var colorScheme

    let title: String?
    let icon: String?
    let footer: String?
    @ViewBuilder let headerTrailing: HeaderTrailing
    @ViewBuilder let content: Content

    init(
        _ title: String? = nil,
        icon: String? = nil,
        footer: String? = nil,
        @ViewBuilder headerTrailing: () -> HeaderTrailing,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.icon = icon
        self.footer = footer
        self.headerTrailing = headerTrailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            if (title != nil && !(title?.isEmpty ?? true)) || HeaderTrailing.self != EmptyView.self {
                HStack(alignment: .center, spacing: 6) {
                    if let title, !title.isEmpty {
                        HStack(spacing: 6) {
                            if let icon, !icon.isEmpty {
                                Image(systemName: icon)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }

                            Text(title)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.primary)
                        }
                    }

                    Spacer(minLength: DS.Spacing.sm)

                    headerTrailing
                }
                .padding(.horizontal, DS.Spacing.xxs)
            }

            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous))
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                    .fill(DS.Surface.cardBackground(colorScheme))
                    .shadow(
                        color: colorScheme == .dark ? .clear : Color.black.opacity(0.04),
                        radius: 2,
                        x: 0,
                        y: 1
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                    .strokeBorder(DS.Surface.cardBorder(colorScheme), lineWidth: 1)
            )

            if let footer, !footer.isEmpty {
                Text(footer)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, DS.Spacing.xxs)
            }
        }
    }
}

extension SettingsGroup where HeaderTrailing == EmptyView {
    init(
        _ title: String? = nil,
        icon: String? = nil,
        footer: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.icon = icon
        self.footer = footer
        self.headerTrailing = EmptyView()
        self.content = content()
    }
}

struct SettingsGroupRow<Trailing: View>: View {
    let title: String
    let subtitle: String?
    var alignment: VerticalAlignment = .center
    @ViewBuilder let trailing: Trailing

    init(
        _ title: String,
        subtitle: String? = nil,
        alignment: VerticalAlignment = .center,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.alignment = alignment
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: alignment, spacing: DS.Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: DS.Spacing.sm)

            trailing
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 38)
    }
}

struct SettingsDisclosureSection<Content: View>: View {
    let title: String
    @Binding var isExpanded: Bool
    let showContentHairline: Bool
    @ViewBuilder let content: () -> Content
    @State private var isHovered = false

    init(
        _ title: String,
        isExpanded: Binding<Bool>,
        showContentHairline: Bool = true,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self._isExpanded = isExpanded
        self.showContentHairline = showContentHairline
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 12, alignment: .center)

                    Text(title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)

                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(isHovered ? Color.primary.opacity(0.03) : Color.clear)
            .onHover { isHovered = $0 }

            if isExpanded {
                if showContentHairline {
                    SettingsHairline(leadingInset: 14)
                }

                VStack(alignment: .leading, spacing: 0) {
                    content()
                }
            }
        }
    }
}

// MARK: - Sidebar Badge & Status Pills

struct SidebarIconBadge: View {
    let systemName: String
    let color: Color
    var isSelected: Bool = false

    var body: some View {
        RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
            .fill(color.gradient)
            .frame(width: 22, height: 22)
            .overlay(
                Image(systemName: systemName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
            )
            .opacity(isSelected ? 1.0 : 0.92)
    }
}

struct StatusBadgePill: View {
    let title: String
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(spacing: DS.Spacing.xxs) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)

            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, DS.Spacing.xs)
        .padding(.vertical, 3)
        .background(
            Capsule()
                .fill(tint.opacity(0.12))
        )
    }
}

struct CapabilityTag: View {
    let text: String
    var systemImage: String? = nil

    var body: some View {
        HStack(spacing: DS.Spacing.xxs) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .medium))
            }
            Text(text)
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, DS.Spacing.xs)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .fill(Color.primary.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: DS.hairline)
        )
    }
}

struct SettingsInlineBanner: View {
    enum Tone {
        case success
        case warning
        case error
        case info

        var tint: Color {
            switch self {
            case .success: return .green
            case .warning: return .orange
            case .error: return .red
            case .info: return .accentColor
            }
        }

        var icon: String {
            switch self {
            case .success: return "checkmark.circle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .error: return "xmark.octagon.fill"
            case .info: return "info.circle.fill"
            }
        }
    }

    let message: String
    let tone: Tone
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: DS.Spacing.xs) {
            Image(systemName: tone.icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tone.tint)
                .padding(.top, 1)

            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: DS.Spacing.xs)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .controlSize(.small)
            }
        }
        .padding(DS.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .fill(tone.tint.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(tone.tint.opacity(0.28), lineWidth: DS.hairline)
        )
    }
}

// MARK: - Path Chips & Finder Helpers

enum PathDisplayHelper {
    static func expandedPath(_ raw: String, relativeTo baseDir: String? = nil) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let expanded = (trimmed as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") {
            return URL(fileURLWithPath: expanded).standardizedFileURL.path
        }

        if let baseDir {
            let trimmedBase = baseDir.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedBase.isEmpty {
                let expandedBase = (trimmedBase as NSString).expandingTildeInPath
                return URL(fileURLWithPath: expandedBase)
                    .appendingPathComponent(trimmed)
                    .standardizedFileURL.path
            }
        }

        return expanded
    }

    static func abbreviatedPath(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        if trimmed == homePath {
            return "~"
        }
        if trimmed.hasPrefix(homePath + "/") {
            return "~" + trimmed.dropFirst(homePath.count)
        }
        return trimmed
    }

    static func canReveal(_ raw: String, relativeTo baseDir: String? = nil) -> Bool {
        let resolved = expandedPath(raw, relativeTo: baseDir)
        guard !resolved.isEmpty else { return false }
        if FileManager.default.fileExists(atPath: resolved) {
            return true
        }
        let parent = URL(fileURLWithPath: resolved).deletingLastPathComponent().path
        return FileManager.default.fileExists(atPath: parent)
    }

    static func revealInFinder(_ raw: String, relativeTo baseDir: String? = nil) {
        let resolved = expandedPath(raw, relativeTo: baseDir)
        guard !resolved.isEmpty else { return }

        let url = URL(fileURLWithPath: resolved)
        if FileManager.default.fileExists(atPath: resolved) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }

        let parent = url.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: parent.path) {
            NSWorkspace.shared.open(parent)
        }
    }
}

struct PathChipRow: View {
    let title: String
    let subtitle: String?
    let path: String
    var placeholder: String = "Not selected"
    var icon: String = "folder.fill"
    var baseDirectory: String? = nil
    var chooseTitle: String = "Choose…"
    let onChoose: () -> Void

    init(
        _ title: String,
        subtitle: String? = nil,
        path: String,
        placeholder: String = "Not selected",
        icon: String = "folder.fill",
        baseDirectory: String? = nil,
        chooseTitle: String = "Choose…",
        onChoose: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.path = path
        self.placeholder = placeholder
        self.icon = icon
        self.baseDirectory = baseDirectory
        self.chooseTitle = chooseTitle
        self.onChoose = onChoose
    }

    private var trimmedPath: String {
        path.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var fullResolvedPath: String {
        PathDisplayHelper.expandedPath(trimmedPath, relativeTo: baseDirectory)
    }

    private var displayPath: String {
        trimmedPath.isEmpty ? placeholder : PathDisplayHelper.abbreviatedPath(trimmedPath)
    }

    var body: some View {
        HStack(alignment: .center, spacing: DS.Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(minWidth: 140, maxWidth: 220, alignment: .leading)

            Spacer(minLength: DS.Spacing.xs)

            HStack(spacing: DS.Spacing.xs) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(trimmedPath.isEmpty ? .tertiary : .secondary)

                    Text(displayPath)
                        .font(.system(size: 12))
                        .foregroundStyle(trimmedPath.isEmpty ? .tertiary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.horizontal, DS.Spacing.xs)
                .padding(.vertical, 5)
                .frame(minWidth: 140, maxWidth: 260, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor).opacity(0.85))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: DS.hairline)
                )
                .help(fullResolvedPath.isEmpty ? placeholder : fullResolvedPath)

                if PathDisplayHelper.canReveal(trimmedPath, relativeTo: baseDirectory) {
                    Button {
                        PathDisplayHelper.revealInFinder(trimmedPath, relativeTo: baseDirectory)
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

                Button(chooseTitle, action: onChoose)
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

// MARK: - Auto-Commit Text Inputs (Commit on Submit / Focus Loss Only)

struct AutoCommitTextField: View {
    let placeholder: String
    @Binding var text: String
    var monospaced: Bool = false
    let onCommit: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.roundedBorder)
            .font(monospaced ? .system(size: 12.5, design: .monospaced) : .system(size: 13))
            .focused($isFocused)
            .onSubmit {
                onCommit()
            }
            .onChange(of: isFocused) { oldValue, newValue in
                if oldValue && !newValue {
                    onCommit()
                }
            }
    }
}

struct AutoCommitSecureField: View {
    let placeholder: String
    @Binding var text: String
    let onCommit: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        SecureField(placeholder, text: $text)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 13))
            .focused($isFocused)
            .onSubmit {
                onCommit()
            }
            .onChange(of: isFocused) { oldValue, newValue in
                if oldValue && !newValue {
                    onCommit()
                }
            }
    }
}

struct AutoCommitTextEditor: View {
    @Binding var text: String
    let onCommit: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        TextEditor(text: $text)
            .font(.system(size: 13))
            .focused($isFocused)
            .onChange(of: isFocused) { oldValue, newValue in
                if oldValue && !newValue {
                    onCommit()
                }
            }
    }
}

// MARK: - Tag Wrapping Layout

struct TagFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? currentX, height: currentY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(size))
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
