import FridayChat
import SwiftUI

struct TodayContextView: View {
    let service: ContextService
    @State private var items: [TodayItem] = []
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
                            MarkdownView(core)
                                .padding(.vertical, 4)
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
                                    if !note.title.isEmpty {
                                        Text(note.title)
                                            .font(.headline)
                                    }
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

struct DaysContextView: View {
    let service: ContextService
    @State private var period = ChroniclePeriod.today
    @State private var summaries: [ChronicleSummary] = []
    @State private var loaded = false
    @State private var failure: ContextFailure?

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
            } else if let failure, summaries.isEmpty {
                Section {
                    ContextErrorView(failure: failure) { Task { await load() } }
                        .listRowBackground(Color.clear)
                }
            } else if summaries.isEmpty {
                Section {
                    ContentUnavailableView(
                        "Nothing Recorded",
                        systemImage: "calendar",
                        description: Text("No summaries for \(period.title.lowercased()) yet.")
                    )
                    .listRowBackground(Color.clear)
                }
            } else {
                Section("Summary") {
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
            summaries = try await service.chronicle(period: period)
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
