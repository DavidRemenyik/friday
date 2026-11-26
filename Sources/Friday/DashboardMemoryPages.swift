import AppKit
import FridayUI
import SwiftUI

struct TimelinePage: View {
    private struct SummaryEntry: Identifiable {
        let id: String
        let level: String
        let time: Date
        let text: String
    }

    private struct ActivityEntry: Identifiable {
        let id: Int
        let time: Date
        let app: String
        let title: String
        let preview: String
    }

    private struct TimeEntry: Identifiable {
        let id: String
        let name: String
        let seconds: Double
    }

    @State private var summaries: [SummaryEntry] = []
    @State private var activities: [ActivityEntry] = []
    @State private var times: [TimeEntry] = []
    @State private var loading = false

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    var body: some View {
        DashboardScroll {
            DashboardSection {
                HStack {
                    Text("Today’s Summary")
                    Spacer()
                    Button {
                        Task { await reload() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(loading)
                }
            } content: {
                if summaries.isEmpty {
                    Text(activities.isEmpty
                         ? "Nothing captured yet. Friday quietly records your front window locally as you work."
                         : "No summary written yet today. Friday summarizes each completed hour automatically.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(Array(summaries.enumerated()), id: \.element.id) { idx, entry in
                        if idx > 0 { DashboardDivider() }
                        VStack(alignment: .leading, spacing: FridayStyle.Space.xs) {
                            if entry.level == "hour" {
                                Text(Self.timeFormatter.string(from: entry.time))
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(FridayStyle.accent)
                            }
                            Text(entry.text)
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            DashboardSection {
                HStack {
                    Text("Recent Activity")
                    Spacer()
                    Text("Last 4 hours")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } content: {
                if activities.isEmpty {
                    Text("No window activity captured in the last 4 hours.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(activities.enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 { DashboardDivider() }
                        HStack(alignment: .top, spacing: FridayStyle.Space.md) {
                            Text(Self.timeFormatter.string(from: item.time))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 42, alignment: .leading)
                                .padding(.top, 2)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: FridayStyle.Space.sm) {
                                    Text(item.app)
                                        .font(.body.weight(.medium))
                                        .lineLimit(1)
                                    if !item.title.isEmpty {
                                        Text(item.title)
                                            .font(.callout)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                }
                                if !item.preview.isEmpty {
                                    Text(item.preview)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 1)
                    }
                }
            }

            DashboardSection("Time Today") {
                if times.isEmpty {
                    Text("No foreground time recorded today yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(times.enumerated()), id: \.element.id) { idx, row in
                        if idx > 0 { DashboardDivider() }
                        HStack(spacing: FridayStyle.Space.md) {
                            Text(row.name)
                                .font(.body)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer()
                            Text(formatDuration(row.seconds))
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .task { await reload() }
    }

    private func reload() async {
        loading = true
        defer { loading = false }

        async let summaryResult = Chronicle.runTool("activity_summary", ["period": "today"])
        async let recentResult = Chronicle.runTool("recent_activity", ["minutes": 240])
        async let timeResult = Chronicle.runTool("time_report", ["range": "today"])

        let summaryRows = (await summaryResult)?["summaries"] as? [JSON] ?? []
        summaries = summaryRows.compactMap { row in
            guard let text = row["summary_text"] as? String, !text.isEmpty,
                  let key = row["period_key"] as? Double else { return nil }
            let level = row["level"] as? String ?? "hour"
            return SummaryEntry(id: "\(level)-\(key)", level: level, time: Date(timeIntervalSince1970: key), text: text)
        }

        let activityRows = (await recentResult)?["activity"] as? [JSON] ?? []
        activities = activityRows.reversed().compactMap { row in
            guard let id = row["id"] as? Int, let app = row["app"] as? String else { return nil }
            let timestamp = (row["last_seen_at"] as? Double) ?? (row["captured_at"] as? Double) ?? 0
            let title = (row["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let content = row["content"] as? String ?? ""
            let firstLine = content.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty } ?? ""
            return ActivityEntry(id: id, time: Date(timeIntervalSince1970: timestamp), app: app, title: title, preview: firstLine)
        }

        let timeRows = (await timeResult)?["time"] as? [JSON] ?? []
        times = timeRows.compactMap { row in
            guard let name = row["name"] as? String, let seconds = row["seconds"] as? Double else { return nil }
            return TimeEntry(id: name, name: name, seconds: seconds)
        }
    }

    private func formatDuration(_ seconds: Double) -> String {
        let total = Int(round(seconds))
        if total < 60 { return "< 1m" }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours == 0 { return "\(minutes)m" }
        return minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m"
    }
}

struct WikiPage: View {
    private struct PageItem: Identifiable {
        let id: String
        let name: String
        let type: String
        let summary: String
    }

    private struct FactItem: Identifiable {
        let id: String
        let text: String
        let at: Date?
    }

    private struct PageDetail {
        let name: String
        let type: String
        let summary: String
        let facts: [FactItem]
    }

    @State private var searchQuery = ""
    @State private var pages: [PageItem] = []
    @State private var selectedName: String?
    @State private var detail: PageDetail?

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    var body: some View {
        DashboardScroll {
            if pages.isEmpty && searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                DashboardSection("Wiki") {
                    Text("No wiki pages yet. Friday builds pages for people, projects, organizations, tools, and topics automatically after a few hours of use.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(alignment: .top, spacing: FridayStyle.Space.lg) {
                    DashboardSection {
                        HStack {
                            Text("Pages")
                            Spacer()
                            Text("\(pages.count)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } content: {
                        HStack(spacing: FridayStyle.Space.sm) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                            TextField("Search wiki…", text: $searchQuery)
                                .textFieldStyle(.plain)
                                .onChange(of: searchQuery) { _, _ in
                                    Task { await reloadPages() }
                                }
                            if !searchQuery.isEmpty {
                                Button {
                                    searchQuery = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if pages.isEmpty {
                            DashboardDivider()
                            Text("No pages match “\(searchQuery)”.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        } else {
                            DashboardDivider()
                            VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
                                ForEach(pages) { page in
                                    let selected = selectedName == page.name
                                    Button {
                                        Task { await selectPage(page.name) }
                                    } label: {
                                        VStack(alignment: .leading, spacing: FridayStyle.Space.xs) {
                                            HStack(spacing: FridayStyle.Space.sm) {
                                                Text(page.name)
                                                    .font(.callout.weight(selected ? .semibold : .medium))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                Spacer(minLength: 4)
                                                typeBadge(page.type)
                                            }
                                            if !page.summary.isEmpty {
                                                Text(page.summary)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                                    .truncationMode(.tail)
                                            }
                                        }
                                        .padding(FridayStyle.Space.sm + 2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(DashboardTileBackground(selected: selected))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .frame(minWidth: 210, idealWidth: 250, maxWidth: 270)

                    DashboardSection(detail?.name ?? "Details") {
                        if let detail {
                            HStack(spacing: FridayStyle.Space.sm) {
                                typeBadge(detail.type)
                                Text("\(detail.facts.count) \(detail.facts.count == 1 ? "fact" : "facts")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }

                            if !detail.summary.isEmpty {
                                Text(detail.summary)
                                    .font(.callout)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            DashboardDivider()

                            if detail.facts.isEmpty {
                                Text("No dated facts recorded yet.")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(Array(detail.facts.enumerated()), id: \.element.id) { idx, fact in
                                    if idx > 0 { DashboardDivider() }
                                    VStack(alignment: .leading, spacing: 2) {
                                        if let at = fact.at {
                                            Text(Self.dateFormatter.string(from: at))
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                        Text(fact.text)
                                            .font(.callout)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        } else {
                            Text("Select a page to read its summary and dated facts.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .task { await reloadPages() }
    }

    private func reloadPages() async {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows: [JSON]
        if query.isEmpty {
            rows = Personal.pages(limit: 100)
        } else {
            rows = (await Personal.runTool("wiki_search", ["query": query]))?["pages"] as? [JSON] ?? []
        }
        pages = rows.compactMap { row in
            guard let name = row["name"] as? String else { return nil }
            let type = row["type"] as? String ?? "topic"
            let summary = row["summary"] as? String ?? ""
            return PageItem(id: name, name: name, type: type, summary: summary)
        }
        if let selectedName, pages.contains(where: { $0.name == selectedName }) {
            await selectPage(selectedName)
        } else if let first = pages.first {
            await selectPage(first.name)
        } else {
            selectedName = nil
            detail = nil
        }
    }

    private func selectPage(_ name: String) async {
        selectedName = name
        guard let page = (await Personal.runTool("wiki_page", ["name": name]))?["page"] as? JSON else {
            detail = nil
            return
        }
        let rawFacts = page["facts"] as? [JSON] ?? []
        let facts = rawFacts.reversed().enumerated().compactMap { idx, item -> FactItem? in
            guard let text = item["text"] as? String, !text.isEmpty else { return nil }
            let at = (item["at"] as? Double).map { Date(timeIntervalSince1970: $0) }
            return FactItem(id: "\(idx)-\(text)", text: text, at: at)
        }
        detail = PageDetail(
            name: page["name"] as? String ?? name,
            type: page["type"] as? String ?? "topic",
            summary: page["summary"] as? String ?? "",
            facts: facts
        )
    }

    private func typeBadge(_ type: String) -> some View {
        let color = typeColor(type)
        return Text(type.capitalized)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.16)))
    }

    private func typeColor(_ type: String) -> Color {
        switch type.lowercased() {
        case "person": return FridayStyle.accent
        case "project": return .blue
        case "org": return .purple
        case "tool": return FridayStyle.statusOK
        default: return .secondary
        }
    }
}

struct AboutYouPage: View {
    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var draft = ""
    @State private var saved = ""
    @State private var showSaved = false

    private var hasUnsaved: Bool { draft != saved }

    private var isGlassActive: Bool {
        GlassSettings.isGlassActive(
            GlassSettings.resolvedStyle(glassStyleRaw, reduceTransparency: reduceTransparency),
            reduceTransparency: reduceTransparency
        )
    }

    private var editorSurface: Color {
        guard isGlassActive else { return FridayStyle.editorFill }
        return colorScheme == .dark ? Color.black.opacity(0.28) : Color.white.opacity(0.56)
    }

    var body: some View {
        DashboardScroll {
            DashboardSection("About you (profile.md)") {
                VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
                    Text("Friday refreshes this profile about weekly from your activity and wiki, and keeps your edits.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    TextEditor(text: $draft)
                        .font(.callout)
                        .scrollContentBackground(.hidden)
                        .scrollIndicators(.hidden)
                        .frame(minHeight: 220, maxHeight: 320)
                        .padding(FridayStyle.Space.xs)
                        .background(
                            RoundedRectangle(cornerRadius: FridayStyle.Radius.sm, style: .continuous)
                                .fill(editorSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: FridayStyle.Radius.sm, style: .continuous)
                                .strokeBorder(FridayStyle.border, lineWidth: 1)
                        )
                        .onChange(of: draft) { _, _ in showSaved = false }

                    HStack(spacing: FridayStyle.Space.sm) {
                        Text("\(min(draft.count, 1500)) / 1500 characters")
                            .font(.caption)
                            .foregroundStyle(draft.count > 1500 ? FridayStyle.statusWarn : .secondary)
                        if showSaved {
                            Label("Saved", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(FridayStyle.statusOK)
                        }
                        Spacer()
                        Button("Save") {
                            Personal.profile = draft
                            saved = Personal.profile
                            draft = saved
                            showSaved = true
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(!hasUnsaved)
                    }
                }
            }
        }
        .onAppear {
            saved = Personal.profile
            draft = saved
        }
    }
}

struct RemindersPage: View {
    private struct HistoryEntry: Identifiable {
        let id: String
        let at: String
        let kind: String
        let text: String
    }

    @State private var reminders: [Proactive.Reminder] = []
    @State private var morningBrief = false
    @State private var morningTime = "08:45"
    @State private var eveningWrap = false
    @State private var eveningTime = "16:45"
    @State private var nudges = true
    @State private var history: [HistoryEntry] = []
    @FocusState private var focusedField: String?

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        DashboardScroll {
            DashboardSection {
                HStack {
                    Text("Upcoming Reminders")
                    Spacer()
                    Text(reminders.isEmpty ? "None" : "\(reminders.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } content: {
                if reminders.isEmpty {
                    Text("No upcoming reminders. Ask Friday to remind you about anything.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(reminders.enumerated()), id: \.element.id) { idx, reminder in
                        if idx > 0 { DashboardDivider() }
                        HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(reminder.text)
                                    .font(.body.weight(.medium))
                                    .fixedSize(horizontal: false, vertical: true)
                                HStack(spacing: FridayStyle.Space.sm) {
                                    Text(Self.dateFormatter.string(from: reminder.at))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    if let label = repeatLabel(reminder) {
                                        Text(label)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(FridayStyle.accent)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(FridayStyle.accentSoft))
                                    }
                                    if reminder.prompt {
                                        Text("Prompt")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.blue)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(Color.blue.opacity(0.16)))
                                    }
                                }
                            }
                            Spacer()
                            Button("Cancel") {
                                Proactive.shared.cancel(reminder.id)
                                reminders = Proactive.shared.reminders
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(.vertical, 1)
                    }
                }
            }

            DashboardSection("Briefs & Nudges") {
                HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Morning brief")
                            .font(.body.weight(.medium))
                        Text("Yesterday’s highlights, open flags, and today’s focus.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    TextField("HH:mm", text: $morningTime)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout.monospacedDigit())
                        .frame(width: 68)
                        .focused($focusedField, equals: "morning")
                        .onSubmit(saveMorningTime)
                        .onChange(of: focusedField) { old, _ in if old == "morning" { saveMorningTime() } }
                        .disabled(!morningBrief)
                    Toggle("", isOn: Binding(
                        get: { morningBrief },
                        set: { enabled in
                            morningBrief = enabled
                            Proactive.shared.morningBrief = enabled
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                DashboardDivider()

                HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Evening wrap")
                            .font(.body.weight(.medium))
                        Text("What moved today and what is still unfinished.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    TextField("HH:mm", text: $eveningTime)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout.monospacedDigit())
                        .frame(width: 68)
                        .focused($focusedField, equals: "evening")
                        .onSubmit(saveEveningTime)
                        .onChange(of: focusedField) { old, _ in if old == "evening" { saveEveningTime() } }
                        .disabled(!eveningWrap)
                    Toggle("", isOn: Binding(
                        get: { eveningWrap },
                        set: { enabled in
                            eveningWrap = enabled
                            Proactive.shared.eveningWrap = enabled
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                DashboardDivider()

                HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Nudges")
                            .font(.body.weight(.medium))
                        Text("Short proactive tips and check-ins, capped at 4 per day.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { nudges },
                        set: { enabled in
                            nudges = enabled
                            Proactive.shared.nudges = enabled
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }

            DashboardSection("Last Delivered Messages") {
                if history.isEmpty {
                    Text("No reminders, briefs, or nudges have been delivered yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(history.enumerated()), id: \.element.id) { idx, entry in
                        if idx > 0 { DashboardDivider() }
                        HStack(alignment: .top, spacing: FridayStyle.Space.md) {
                            Text(entry.kind.capitalized)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(kindColor(entry.kind))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(kindColor(entry.kind).opacity(0.16)))
                                .frame(minWidth: 70, alignment: .center)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.text)
                                    .font(.callout)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(entry.at)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
        .task { await reload() }
    }

    private func reload() async {
        reminders = Proactive.shared.reminders
        morningBrief = Proactive.shared.morningBrief
        morningTime = Proactive.shared.morningTime
        eveningWrap = Proactive.shared.eveningWrap
        eveningTime = Proactive.shared.eveningTime
        nudges = Proactive.shared.nudges

        let rows = (await Proactive.runTool("nudge_history", [:]))?["history"] as? [JSON] ?? []
        history = rows.prefix(15).enumerated().compactMap { idx, row in
            guard let text = row["text"] as? String else { return nil }
            let at = row["at"] as? String ?? ""
            let kind = row["kind"] as? String ?? "nudge"
            return HistoryEntry(id: "\(idx)-\(at)-\(kind)", at: at, kind: kind, text: text)
        }
    }

    private func saveMorningTime() {
        Proactive.shared.morningTime = morningTime.trimmingCharacters(in: .whitespacesAndNewlines)
        morningTime = Proactive.shared.morningTime
    }

    private func saveEveningTime() {
        Proactive.shared.eveningTime = eveningTime.trimmingCharacters(in: .whitespacesAndNewlines)
        eveningTime = Proactive.shared.eveningTime
    }

    private func repeatLabel(_ reminder: Proactive.Reminder) -> String? {
        if let minutes = reminder.everyMinutes, minutes > 0 {
            return "Every \(minutes)m"
        }
        return reminder.repeat == "none" ? nil : reminder.repeat.capitalized
    }

    private func kindColor(_ kind: String) -> Color {
        switch kind.lowercased() {
        case "reminder": return FridayStyle.accent
        case "prompt": return .blue
        case "morning", "evening": return FridayStyle.statusOK
        default: return .secondary
        }
    }
}
