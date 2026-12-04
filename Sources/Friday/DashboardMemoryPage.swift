import AppKit
import SwiftUI

struct MemoryPage: View {
    @State private var coreDraft = ""
    @State private var savedCore = ""
    @State private var showSaved = false
    @State private var searchQuery = ""
    @State private var items: [Memory.Item] = []
    @State private var titles: [String: String] = [:]
    @State private var commits: [Memory.Commit] = []
    @State private var dreaming = false
    @State private var dreamMessage = ""
    @State private var editingID: String?
    @State private var editDraft = ""
    @State private var pendingDelete: Memory.Item?

    private var hasUnsavedCore: Bool { coreDraft != savedCore }

    var body: some View {
        DashboardScroll {
            DashboardSection("Core Memory (core.md)") {
                VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
                    DashboardTextEditor(text: $coreDraft)
                        .onChange(of: coreDraft) { _, _ in showSaved = false }

                    HStack(spacing: FridayStyle.Space.sm) {
                        Text("\(min(coreDraft.count, 2000)) / 2000 characters")
                            .font(.caption)
                            .foregroundStyle(coreDraft.count > 2000 ? FridayStyle.statusWarn : .secondary)
                        if showSaved {
                            Label("Saved", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(FridayStyle.statusOK)
                        }
                        Spacer()
                        Button("Open Memory Folder") {
                            NSWorkspace.shared.open(Memory.shared.root)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("Save") {
                            Memory.shared.core = coreDraft
                            savedCore = Memory.shared.core
                            coreDraft = savedCore
                            showSaved = true
                            reloadMemories()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(!hasUnsavedCore)
                    }
                }
            }

            DashboardSection {
                HStack {
                    Text("Markdown Notes & People")
                    Spacer()
                    if !dreamMessage.isEmpty {
                        Text(dreamMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button(dreaming ? "Shrinking…" : "Shrink Memory") {
                        runDream()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(dreaming)
                    Text("\(items.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } content: {
                HStack(spacing: FridayStyle.Space.sm) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search notes and people…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .onChange(of: searchQuery) { _, _ in reloadMemories() }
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

                if items.isEmpty {
                    DashboardDivider()
                    Text(searchQuery.isEmpty ? "No saved notes yet." : "No notes match “\(searchQuery)”.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, FridayStyle.Space.xs)
                } else {
                    ForEach(items, id: \.id) { item in
                        let kindTint = kindColor(item.kind)
                        DashboardDivider()
                        HStack(alignment: .top, spacing: FridayStyle.Space.md) {
                            Text(item.kind.capitalized)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(kindTint)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(kindTint.opacity(0.16)))
                                .frame(minWidth: 74, alignment: .center)
                            if editingID == item.id {
                                VStack(alignment: .trailing, spacing: FridayStyle.Space.xs) {
                                    TextField("Memory", text: $editDraft, axis: .vertical)
                                        .textFieldStyle(.roundedBorder)
                                        .lineLimit(1...6)
                                        .onSubmit { saveEdit(item) }
                                    HStack(spacing: FridayStyle.Space.sm) {
                                        Button("Cancel") { editingID = nil }
                                            .buttonStyle(.bordered)
                                            .controlSize(.small)
                                        Button("Save") { saveEdit(item) }
                                            .buttonStyle(.borderedProminent)
                                            .controlSize(.small)
                                            .disabled(!canSaveEdit(item))
                                    }
                                }
                            } else {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.callout.weight(.medium))
                                    Text(item.text)
                                        .font(.callout)
                                        .fixedSize(horizontal: false, vertical: true)
                                    let related = item.links.compactMap { titles[$0] }
                                    if !related.isEmpty {
                                        Text("Related: " + related.joined(separator: ", "))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(item.id)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Button {
                                    editDraft = item.text
                                    editingID = item.id
                                } label: {
                                    Image(systemName: "pencil")
                                }
                                .buttonStyle(.borderless)
                                .help("Edit this memory")
                                Button {
                                    pendingDelete = item
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .help("Delete this memory")
                            }
                        }
                    }
                }
            }

            if !commits.isEmpty {
                DashboardSection("Git History") {
                    ForEach(Array(commits.enumerated()), id: \.element.id) { idx, commit in
                        if idx > 0 { DashboardDivider() }
                        HStack(spacing: FridayStyle.Space.sm) {
                            Text(commit.id)
                                .font(.caption.monospaced())
                                .foregroundStyle(FridayStyle.accent)
                            Text(commit.message)
                                .font(.caption)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer()
                            Text(commit.date)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .onAppear {
            savedCore = Memory.shared.core
            coreDraft = savedCore
            reloadMemories()
        }
        .confirmationDialog("Delete this memory?", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        ), presenting: pendingDelete) { item in
            Button("Delete", role: .destructive) {
                Memory.shared.delete(id: item.id)
                if editingID == item.id { editingID = nil }
                reloadMemories()
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(item.text)
        }
    }

    private func reloadMemories() {
        items = Memory.shared.search(searchQuery, limit: 100)
        titles = Dictionary(uniqueKeysWithValues: Memory.shared.allNotes().map { ($0.id, $0.title) })
        commits = Memory.shared.recentCommits(limit: 8)
    }

    private func runDream() {
        dreaming = true
        dreamMessage = ""
        Task {
            let changed = await Memory.shared.dream(force: true)
            await MainActor.run {
                dreaming = false
                dreamMessage = changed ? "Consolidated" : "Already clean"
                savedCore = Memory.shared.core
                coreDraft = savedCore
                reloadMemories()
            }
        }
    }

    private func canSaveEdit(_ item: Memory.Item) -> Bool {
        let text = editDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && text != item.text
    }

    private func saveEdit(_ item: Memory.Item) {
        guard canSaveEdit(item) else { return }
        Memory.shared.update(id: item.id, text: editDraft)
        editingID = nil
        reloadMemories()
    }

    private func kindColor(_ kind: String) -> Color {
        switch kind.lowercased() {
        case "preference": return FridayStyle.accent
        case "procedure": return .blue
        case "person": return .purple
        default: return .secondary
        }
    }
}
