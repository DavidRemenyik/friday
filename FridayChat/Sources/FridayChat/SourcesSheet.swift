import SwiftUI

struct SourcesButton: View {
    let sources: [ChatSource]
    let onOpen: () -> Void

    private var badgeSources: [ChatSource] {
        var seen = Set<String>()
        var picked: [ChatSource] = []
        for source in sources {
            let domain = sourceDomain(source).lowercased()
            if seen.insert(domain).inserted {
                picked.append(source)
                if picked.count == 3 { break }
            }
        }
        return picked
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 6) {
                HStack(spacing: -5) {
                    ForEach(Array(badgeSources.enumerated()), id: \.offset) { _, source in
                        SourceBadgeIcon(source: source, size: 16)
                            .overlay(Circle().stroke(ChatTheme.background, lineWidth: 1.5))
                    }
                }
                Text("Sources")
                    .font(ChatTheme.doto(size: 12, weight: 700))
                    .foregroundStyle(ChatTheme.inkPrimary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .fridayGlass(in: Capsule(), interactive: true, borderColor: ChatTheme.hairlineStrong)
        }
        .buttonStyle(.plain)
    }
}

private struct SourceBadgeIcon: View {
    let source: ChatSource
    let size: CGFloat

    private var initial: String {
        String(sourceDomain(source).prefix(1)).uppercased()
    }

    var body: some View {
        ZStack {
            Circle().fill(ChatTheme.mintSoft)
            Text(initial)
                .font(.system(size: size * 0.56, weight: .bold))
                .foregroundStyle(ChatTheme.mint)
        }
        .frame(width: size, height: size)
    }
}

struct SourcesSheet: View {
    let sources: [ChatSource]
    let highlighted: [ChatSource]
    let queries: [String]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    init(sources: [ChatSource], highlighted: [ChatSource] = [], queries: [String]) {
        self.sources = sources
        self.highlighted = highlighted
        self.queries = queries
    }

    private var remaining: [ChatSource] {
        guard !highlighted.isEmpty else { return sources }
        let keys = Set(highlighted.map(\.normalizedURLKey))
        return sources.filter { !keys.contains($0.normalizedURLKey) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !highlighted.isEmpty {
                        sourcesSection(title: "Cited here (\(highlighted.count))", items: highlighted)
                    }

                    if !remaining.isEmpty {
                        let title = highlighted.isEmpty ? "Sources (\(remaining.count))" : "More sources (\(remaining.count))"
                        sourcesSection(title: title, items: remaining)
                    }

                    if !queries.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Search queries")
                                .font(ChatTheme.doto(size: 13, weight: 800))
                                .foregroundStyle(ChatTheme.inkSecondary)
                                .padding(.horizontal, 4)

                            VStack(spacing: 6) {
                                ForEach(queries, id: \.self) { query in
                                    HStack(spacing: 8) {
                                        Image(systemName: "magnifyingglass")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(ChatTheme.mint)
                                        Text(query)
                                            .font(.subheadline)
                                            .foregroundStyle(ChatTheme.inkPrimary)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .fridayGlass(in: RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous))
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(ChatTheme.background.ignoresSafeArea())
            .navigationTitle("Sources")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(ChatTheme.mint)
                }
            }
        }
        .tint(ChatTheme.mint)
    }

    private func sourcesSection(title: String, items: [ChatSource]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(ChatTheme.doto(size: 13, weight: 800))
                .foregroundStyle(ChatTheme.inkSecondary)
                .padding(.horizontal, 4)

            VStack(spacing: 10) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, source in
                    Button {
                        if let url = URL(string: source.url) { openURL(url) }
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    SourceBadgeIcon(source: source, size: 18)
                                    Text(sourceDomain(source))
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(ChatTheme.mint)
                                        .lineLimit(1)
                                }
                                Text(source.title.isEmpty ? sourceDomain(source) : source.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(ChatTheme.inkPrimary)
                                    .multilineTextAlignment(.leading)
                                    .lineLimit(2)
                                if let snippet = source.snippet, !snippet.isEmpty {
                                    Text(snippet)
                                        .font(.footnote)
                                        .foregroundStyle(ChatTheme.inkSecondary)
                                        .multilineTextAlignment(.leading)
                                        .lineLimit(3)
                                }
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(ChatTheme.mint.opacity(0.85))
                                .padding(.top, 2)
                        }
                        .padding(14)
                        .fridayGlass(in: RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous), interactive: true)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
