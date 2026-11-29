import FridayChat
import SwiftUI

struct TodayContextView: View {
    let service: ContextService
    @State private var items: [TodayEntry] = []
    @State private var loaded = false
    @State private var failure: ContextFailure?

    var body: some View {
        Group {
            if !loaded, failure == nil {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let failure, items.isEmpty {
                ContextErrorView(failure: failure) { Task { await load() } }
            } else if items.isEmpty {
                List {
                    ContentUnavailableView(
                        "Nothing on Today",
                        systemImage: "checklist",
                        description: Text("Items from your conversations and Mac activity appear here.")
                    )
                    .listRowBackground(Color.clear)
                }
                .listStyle(.insetGrouped)
            } else {
                List {
                    ForEach(items) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(item.done ? Color.accentColor : Color.secondary)
                            Text(item.text)
                                .strikethrough(item.done)
                                .foregroundStyle(item.done ? .secondary : .primary)
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle("Today")
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        do {
            items = try await service.today()
            failure = nil
            loaded = true
        } catch {
            if let mapped = ContextFailure.from(error) {
                failure = mapped
                loaded = true
            }
        }
    }
}

struct MemoryContextView: View {
    let service: ContextService
    @State private var core = ""
    @State private var notes: [MemoryNote] = []
    @State private var search = ""
    @State private var loaded = false
    @State private var searching = false
    @State private var failure: ContextFailure?
    @State private var adding = false
    @State private var pendingNotice = false

    var body: some View {
        Group {
            if !loaded, failure == nil {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let failure, core.isEmpty, notes.isEmpty {
                ContextErrorView(failure: failure) { Task { await loadAll() } }
            } else if core.isEmpty, notes.isEmpty, search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !pendingNotice {
                List {
                    ContentUnavailableView(
                        "No Memories Yet",
                        systemImage: "brain",
                        description: Text("Notes Friday remembers about you appear here.")
                    )
                    .listRowBackground(Color.clear)
                }
                .listStyle(.insetGrouped)
            } else {
                List {
                    if pendingNotice {
                        Section {
                            Label(
                                "Note saved. It will appear once your Mac has picked it up.",
                                systemImage: "checkmark.circle.fill"
                            )
                            .font(.footnote)
                            .foregroundStyle(Color.accentColor)
                        }
                    }

                    if !core.isEmpty {
                        Section("Core") {
                            Text(core)
                                .textSelection(.enabled)
                        }
                    }

                    Section("Saved Notes") {
                        if searching, notes.isEmpty {
                            HStack {
                                Spacer()
                                ProgressView()
                                Spacer()
                            }
                        } else if notes.isEmpty {
                            Text(search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                 ? "No saved notes yet."
                                 : "No notes match \"\(search)\".")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(notes) { note in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(note.text)
                                        .textSelection(.enabled)
                                    ContextBadge(text: note.kind, tint: .contextTag(note.kind))
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle("Memory")
        .searchable(text: $search, prompt: "Search memories")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add note", systemImage: "plus") { adding = true }
            }
        }
        .sheet(isPresented: $adding) {
            AddMemorySheet(service: service) {
                pendingNotice = true
            }
        }
        .refreshable { await loadAll() }
        .task { await loadAll() }
        .task(id: search) {
            guard loaded else { return }
            if !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
            }
            await loadNotes()
        }
    }

    private func loadAll() async {
        do {
            async let fetchedCore = service.coreMemory()
            async let fetchedNotes = service.recall(query: search)
            let (coreText, savedNotes) = try await (fetchedCore, fetchedNotes)
            core = coreText
            notes = savedNotes
            failure = nil
            loaded = true
        } catch {
            if let mapped = ContextFailure.from(error) {
                failure = mapped
                loaded = true
            }
        }
    }

    private func loadNotes() async {
        searching = true
        defer { searching = false }
        do {
            notes = try await service.recall(query: search)
            failure = nil
        } catch {
            if let mapped = ContextFailure.from(error) {
                failure = mapped
            }
        }
    }
}

private struct AddMemorySheet: View {
    let service: ContextService
    let onSaved: () -> Void
    @State private var text = ""
    @State private var kind = MemoryKind.fact
    @State private var saving = false
    @State private var failure: ContextFailure?
    @Environment(\.dismiss) private var dismiss

    private var canSave: Bool {
        !saving && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What should Friday remember?", text: $text, axis: .vertical)
                        .lineLimit(3...6)
                } footer: {
                    Text("It will appear once Friday on your Mac has picked it up.")
                }

                Section("Kind") {
                    Picker("Kind", selection: $kind) {
                        ForEach(MemoryKind.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                if let failure {
                    Section {
                        Text(failure == .cloudOff
                             ? "Turn on Cloud Context in Friday on your Mac before adding notes."
                             : failureMessage(failure))
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Add Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await save() } }
                            .disabled(!canSave)
                    }
                }
            }
        }
    }

    private func failureMessage(_ failure: ContextFailure) -> String {
        switch failure {
        case .cloudOff: "Turn on Cloud Context in Friday on your Mac before adding notes."
        case .message(let text): text
        }
    }

    private func save() async {
        saving = true
        failure = nil
        do {
            try await service.remember(text: text, kind: kind)
            onSaved()
            dismiss()
        } catch {
            failure = ContextFailure.from(error)
        }
        saving = false
    }
}

struct WikiContextView: View {
    let service: ContextService
    @State private var pages: [WikiSummary] = []
    @State private var search = ""
    @State private var filter = WikiType.all
    @State private var loaded = false
    @State private var failure: ContextFailure?

    private struct QueryKey: Equatable {
        let search: String
        let filter: WikiType
    }

    var body: some View {
        Group {
            if !loaded, failure == nil {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let failure, pages.isEmpty {
                ContextErrorView(failure: failure) { Task { await load() } }
            } else {
                List {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(WikiType.allCases) { kind in
                                    let selected = filter == kind
                                    Button {
                                        filter = kind
                                    } label: {
                                        Text(kind.title)
                                            .font(.footnote.weight(selected ? .semibold : .medium))
                                            .foregroundStyle(selected ? .white : .primary)
                                            .padding(.horizontal, 11)
                                            .padding(.vertical, 6)
                                            .background(
                                                selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary),
                                                in: Capsule()
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .scrollClipDisabled()
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                        .listRowBackground(Color.clear)
                    }

                    if pages.isEmpty {
                        ContentUnavailableView(
                            search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && filter == .all
                                ? "No Wiki Pages Yet"
                                : "No Matching Pages",
                            systemImage: "book.closed",
                            description: Text(
                                search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && filter == .all
                                    ? "Pages for people, projects, and tools you work with appear here."
                                    : "Try another search or clear the filter."
                            )
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        Section {
                            ForEach(pages) { page in
                                NavigationLink(value: page.name) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 8) {
                                            Text(page.name)
                                                .font(.headline)
                                                .lineLimit(1)
                                            Spacer(minLength: 4)
                                            ContextBadge(text: page.type, tint: .contextTag(page.type))
                                        }
                                        if !page.summary.isEmpty {
                                            Text(page.summary)
                                                .font(.subheadline)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(2)
                                        }
                                    }
                                    .padding(.vertical, 2)
                                }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle("Wiki")
        .searchable(text: $search, prompt: "Search wiki")
        .navigationDestination(for: String.self) { name in
            WikiDetailView(service: service, name: name)
        }
        .refreshable { await load() }
        .task(id: QueryKey(search: search, filter: filter)) {
            if loaded, !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
            }
            await load()
        }
    }

    private func load() async {
        do {
            pages = try await service.wikiPages(query: search, type: filter)
            failure = nil
            loaded = true
        } catch {
            if let mapped = ContextFailure.from(error) {
                failure = mapped
                loaded = true
            }
        }
    }
}

private struct WikiDetailView: View {
    let service: ContextService
    let name: String
    @State private var detail: WikiDetail?
    @State private var loaded = false
    @State private var failure: ContextFailure?

    var body: some View {
        Group {
            if !loaded, failure == nil {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let failure, detail == nil {
                ContextErrorView(failure: failure) { Task { await load() } }
            } else if let detail {
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            ContextBadge(text: detail.type, tint: .contextTag(detail.type))
                            if !detail.summary.isEmpty {
                                Text(detail.summary)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    Section("Facts") {
                        if detail.facts.isEmpty {
                            Text("No dated facts recorded yet.")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(detail.facts) { fact in
                                VStack(alignment: .leading, spacing: 3) {
                                    if let dateLabel = fact.dateLabel {
                                        Text(dateLabel)
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(fact.text)
                                        .textSelection(.enabled)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            } else {
                ContentUnavailableView(
                    "Page Not Found",
                    systemImage: "book.closed",
                    description: Text("This wiki page is no longer available.")
                )
            }
        }
        .navigationTitle(detail?.name ?? name)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        do {
            detail = try await service.wikiPage(name: name)
            failure = nil
            loaded = true
        } catch {
            if let mapped = ContextFailure.from(error) {
                failure = mapped
                loaded = true
            }
        }
    }
}

struct ProfileContextView: View {
    let service: ContextService
    @State private var profile = ""
    @State private var loaded = false
    @State private var failure: ContextFailure?

    var body: some View {
        Group {
            if !loaded, failure == nil {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let failure, profile.isEmpty {
                ContextErrorView(failure: failure) { Task { await load() } }
            } else if profile.isEmpty {
                List {
                    ContentUnavailableView(
                        "No Profile Yet",
                        systemImage: "person.text.rectangle",
                        description: Text("Friday writes your profile on your Mac as it learns how you work.")
                    )
                    .listRowBackground(Color.clear)
                }
                .listStyle(.insetGrouped)
            } else {
                List {
                    Section {
                        MarkdownView(profile)
                            .padding(.vertical, 4)
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle("Profile")
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        do {
            profile = try await service.profile()
            failure = nil
            loaded = true
        } catch {
            if let mapped = ContextFailure.from(error) {
                failure = mapped
                loaded = true
            }
        }
    }
}

struct DaysContextView: View {
    let service: ContextService
    @State private var period = ChroniclePeriod.today
    @State private var summaries: [ChronicleSummary] = []
    @State private var times: [TimeBarItem] = []
    @State private var loaded = false
    @State private var failure: ContextFailure?

    private var maxSeconds: Double {
        max(times.map(\.seconds).max() ?? 1, 1)
    }

    var body: some View {
        List {
            Section {
                Picker("Period", selection: $period) {
                    ForEach(ChroniclePeriod.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                .listRowBackground(Color.clear)
            }

            if !loaded, failure == nil {
                Section {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
            } else if let failure, summaries.isEmpty, times.isEmpty {
                Section {
                    ContextErrorView(failure: failure) { Task { await load() } }
                        .listRowBackground(Color.clear)
                }
            } else if summaries.isEmpty, times.isEmpty {
                Section {
                    ContentUnavailableView(
                        "Nothing Recorded",
                        systemImage: "calendar",
                        description: Text("No summaries or tracked time for \(period.title.lowercased()) yet.")
                    )
                    .listRowBackground(Color.clear)
                }
            } else {
                Section("Summary") {
                    if summaries.isEmpty {
                        Text("No summary for \(period.title.lowercased()) yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(summaries) { entry in
                            VStack(alignment: .leading, spacing: 6) {
                                if let heading = summaryHeading(entry) {
                                    Text(heading)
                                        .font(.caption.monospacedDigit().weight(.medium))
                                        .foregroundStyle(.secondary)
                                }
                                MarkdownView(entry.text)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Section("Time") {
                    if times.isEmpty {
                        Text("No foreground time recorded for \(period.title.lowercased()).")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(times) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(item.name)
                                        .lineLimit(1)
                                    Spacer(minLength: 8)
                                    Text(ContextService.formatDuration(item.seconds))
                                        .font(.callout.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                ProgressView(value: item.seconds, total: maxSeconds)
                                    .tint(.accentColor)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Days")
        .refreshable { await load() }
        .task(id: period) {
            loaded = false
            await load()
        }
    }

    private func summaryHeading(_ entry: ChronicleSummary) -> String? {
        guard let date = entry.date else { return nil }
        if entry.level == "hour" {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if entry.level == "day", period == .thisWeek || period == .lastWeek {
            return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        return nil
    }

    private func load() async {
        do {
            async let fetchedSummaries = service.chronicle(period: period)
            async let fetchedTimes = service.timeReport(range: period)
            let (summaryList, timeList) = try await (fetchedSummaries, fetchedTimes)
            summaries = summaryList
            times = timeList
            failure = nil
            loaded = true
        } catch {
            if let mapped = ContextFailure.from(error) {
                failure = mapped
                loaded = true
            }
        }
    }
}
