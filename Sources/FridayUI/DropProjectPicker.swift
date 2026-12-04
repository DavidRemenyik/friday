import AppKit
import SwiftUI

struct DropProjectIcon: View {
    let project: DropProject?
    let size: CGFloat

    private static let images = NSCache<NSString, NSImage>()

    private static let tints: [String: Color] = [
        "gray": Color(red: 0.612, green: 0.639, blue: 0.686), "red": Color(red: 0.973, green: 0.443, blue: 0.443),
        "orange": Color(red: 0.984, green: 0.573, blue: 0.235), "amber": Color(red: 0.984, green: 0.749, blue: 0.141),
        "yellow": Color(red: 0.980, green: 0.800, blue: 0.082), "lime": Color(red: 0.639, green: 0.902, blue: 0.208),
        "green": Color(red: 0.290, green: 0.871, blue: 0.502), "emerald": Color(red: 0.204, green: 0.827, blue: 0.600),
        "teal": Color(red: 0.176, green: 0.831, blue: 0.749), "cyan": Color(red: 0.133, green: 0.827, blue: 0.933),
        "sky": Color(red: 0.220, green: 0.741, blue: 0.973), "blue": Color(red: 0.376, green: 0.647, blue: 0.980),
        "indigo": Color(red: 0.506, green: 0.549, blue: 0.973), "violet": Color(red: 0.655, green: 0.545, blue: 0.980),
        "purple": Color(red: 0.753, green: 0.518, blue: 0.988), "fuchsia": Color(red: 0.910, green: 0.475, blue: 0.976),
        "pink": Color(red: 0.957, green: 0.447, blue: 0.714), "rose": Color(red: 0.984, green: 0.443, blue: 0.522),
    ]

    private static func image(_ path: String) -> NSImage? {
        if let cached = images.object(forKey: path as NSString) { return cached }
        guard let loaded = NSImage(contentsOfFile: path) else { return nil }
        images.setObject(loaded, forKey: path as NSString)
        return loaded
    }

    var body: some View {
        if let path = project?.iconPath, let image = Self.image(path) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        } else if let emoji = project?.emoji {
            Text(emoji)
                .font(.system(size: size * 0.82))
                .frame(width: size, height: size)
        } else if let letters = project?.letters {
            let tint = Self.tints[project?.color ?? ""] ?? Color.white
            Text(letters)
                .font(.system(size: size * 0.5, weight: .bold, design: .monospaced))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous).fill(tint.opacity(0.14)))
        } else {
            Image(systemName: "folder")
                .font(.system(size: size * 0.78, weight: .medium))
                .frame(width: size, height: size)
        }
    }
}

struct DropProjectPicker: View {
    @ObservedObject var state: AppState
    let query: String
    let columnWidth: CGFloat
    let maxHeight: CGFloat
    let glassStyle: GlassStyle
    let glassClarity: Double
    let onMeasuredHeight: (CGFloat) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var hovered: String?
    @State private var contentHeight: CGFloat = 0

    private var isDark: Bool { colorScheme == .dark }
    private var ink: Color { isDark ? IslandTheme.Colors.bubbleGlassDarkText : IslandTheme.Colors.bubbleGlassLightText }
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let matches = state.projectMatches(query)
        let canCreate = !trimmedQuery.isEmpty && !matches.contains { $0.title.caseInsensitiveCompare(trimmedQuery) == .orderedSame }
        let shape = RoundedRectangle(cornerRadius: IslandTheme.Radius.bubble, style: .continuous)
        ScrollView(.vertical) {
            VStack(spacing: 2) {
                ForEach(Array(matches.enumerated()), id: \.element.id) { index, project in
                    row(id: project.id, highlighted: index == 0, action: { state.pickProject(project.path) }) {
                        DropProjectIcon(project: project, size: 18)
                            .foregroundStyle(ink.opacity(0.8))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(project.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(ink)
                                .lineLimit(1)
                            Text((project.path as NSString).abbreviatingWithTildeInPath)
                                .font(.system(size: 10.5))
                                .foregroundStyle(ink.opacity(0.55))
                                .lineLimit(1)
                                .truncationMode(.head)
                        }
                        Spacer(minLength: 0)
                        if project.path == state.dropProjectPath {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(IslandTheme.Colors.accentSystem)
                        }
                    }
                }
                if canCreate {
                    row(id: "new", highlighted: matches.isEmpty, action: { state.createProject(trimmedQuery) }) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(ink.opacity(0.8))
                            .frame(width: 18, height: 18)
                        Text("New project \u{201C}\(trimmedQuery)\u{201D}")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(ink)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                } else if matches.isEmpty {
                    Text("Type a name to start a new project")
                        .font(.system(size: 11.5))
                        .foregroundStyle(ink.opacity(0.6))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 8)
                }
            }
            .padding(5)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: BubbleStackContentHeightKey.self, value: geo.size.height)
                }
            )
        }
        .scrollIndicators(.never)
        .onPreferenceChange(BubbleStackContentHeightKey.self) { height in
            contentHeight = height
            onMeasuredHeight(min(height, maxHeight))
        }
        .frame(width: columnWidth, height: min(max(contentHeight, 40), maxHeight))
        .background(
            DropGlassFill(
                shape: shape,
                style: GlassSettings.effectiveStyle(glassStyle, reduceTransparency: reduceTransparency),
                clarity: glassClarity,
                isDark: isDark
            )
        )
        .clipShape(shape)
    }

    private func row<Content: View>(id: String, highlighted: Bool, action: @escaping () -> Void, @ViewBuilder content: () -> Content) -> some View {
        let lit = hovered == id || (hovered == nil && highlighted)
        return Button(action: action) {
            HStack(spacing: 8) { content() }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(lit ? ink.opacity(0.10) : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                hovered = id
            } else if hovered == id {
                hovered = nil
            }
        }
    }
}
