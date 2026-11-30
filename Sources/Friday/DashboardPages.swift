import AppKit
import FridayUI
import SwiftUI

struct HomePage: View {
    let navigate: (DashboardPage) -> Void
    @ObservedObject private var appState = AppState.shared
    @ObservedObject private var account = Account.shared
    @ObservedObject private var provider = Provider.shared
    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var newTodo = ""
    @State private var editingID: String?
    @State private var editingText = ""
    @ObservedObject private var permissions = Permissions.shared

    private var isGlassActive: Bool {
        GlassSettings.isGlassActive(
            GlassSettings.resolvedStyle(glassStyleRaw, reduceTransparency: reduceTransparency),
            reduceTransparency: reduceTransparency
        )
    }

    private let suggestions: [(symbol: String, prompt: String)] = [
        ("sparkles.tv", "What’s on my screen right now?"),
        ("safari", "Switch to my GitHub tab in Chrome."),
        ("checklist", "Remind me to send the signed lease."),
        ("terminal", "Check how much disk space is left."),
    ]

    var body: some View {
        DashboardScroll {
            DashboardSection("Status") {
                HStack(spacing: FridayStyle.Space.md) {
                    StatusDot(color: modeColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(modeTitle)
                            .font(.body.weight(.medium))
                        Text(modeSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Manage") { navigate(.account) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }

                DashboardDivider()

                HStack(spacing: FridayStyle.Space.sm) {
                    permissionBadges
                    Spacer()
                    Button("Permissions") { navigate(.privacy) }
                        .buttonStyle(.plain)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(FridayStyle.accent)
                }
            }

            HomeCloudSection(navigate: navigate)

            DashboardSection {
                HStack {
                    Text("Today")
                    Spacer()
                    let openCount = appState.today.filter { !$0.done }.count
                    Text(openCount == 0 ? "All clear" : "\(openCount) open")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } content: {
                HStack(spacing: FridayStyle.Space.sm) {
                    Image(systemName: "plus.circle.fill")
                        .foregroundStyle(FridayStyle.accent)
                    TextField("Add a to-do…", text: $newTodo)
                        .textFieldStyle(.plain)
                        .onSubmit(addTodo)
                    if !newTodo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button("Add", action: addTodo)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                }

                if appState.today.isEmpty {
                    DashboardDivider()
                    Text("Nothing on Today yet. Add one above or ask Friday to remind you.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                } else {
                    ForEach(appState.today) { item in
                        DashboardDivider()
                        todoRow(item)
                    }
                }
            }

            DashboardSection("Try saying") {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: FridayStyle.Space.sm), GridItem(.flexible(), spacing: FridayStyle.Space.sm)],
                    spacing: FridayStyle.Space.sm
                ) {
                    ForEach(suggestions, id: \.prompt) { item in
                        HStack(alignment: .top, spacing: FridayStyle.Space.sm) {
                            Image(systemName: item.symbol)
                                .foregroundStyle(FridayStyle.accent)
                                .frame(width: 16)
                                .padding(.top, 1)
                            Text("“\(item.prompt)”")
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(FridayStyle.Space.sm + 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DashboardTileBackground(selected: false))
                    }
                }

                DashboardDivider()

                HStack(spacing: FridayStyle.Space.sm) {
                    Text("Hold")
                        .foregroundStyle(.secondary)
                    KeyCap(label: "Right ⌥")
                    Text("to talk, or tap to toggle an open conversation.")
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
            }
        }
        .onAppear {
            Today.shared.attach(state: AppState.shared)
            Task { await permissions.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await permissions.refresh() }
        }
    }

    @ViewBuilder
    private func todoRow(_ item: TodoItem) -> some View {
        HStack(spacing: FridayStyle.Space.md) {
            Button {
                Today.shared.toggle(item.id)
            } label: {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(item.done ? FridayStyle.accent : .secondary)
            }
            .buttonStyle(.plain)

            if editingID == item.id {
                TextField("To-do", text: $editingText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { commitEdit(item.id) }
                    .onExitCommand { editingID = nil }
                Button("Save") { commitEdit(item.id) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button("Cancel") { editingID = nil }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.text)
                        .strikethrough(item.done, color: .secondary)
                        .foregroundStyle(item.done ? .secondary : .primary)
                        .onTapGesture {
                            editingID = item.id
                            editingText = item.text
                        }
                    Text(item.source)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    editingID = item.id
                    editingText = item.text
                } label: {
                    Image(systemName: "pencil")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Edit")

                Button {
                    if editingID == item.id { editingID = nil }
                    Today.shared.remove(item.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove")
            }
        }
        .padding(.vertical, 1)
    }

    @ViewBuilder
    private var permissionBadges: some View {
        let badges = HStack(spacing: FridayStyle.Space.sm) {
            permissionBadge("Microphone", granted: permissions[.microphone] == .granted)
            permissionBadge("Screen", granted: permissions[.screen] == .granted)
            permissionBadge("Accessibility", granted: permissions[.accessibility] == .granted)
        }
        if #available(macOS 26, *), isGlassActive {
            GlassEffectContainer(spacing: FridayStyle.Space.sm) { badges }
        } else {
            badges
        }
    }

    @ViewBuilder
    private func permissionBadge(_ name: String, granted: Bool) -> some View {
        let content = HStack(spacing: 5) {
            StatusDot(color: granted ? FridayStyle.statusOK : FridayStyle.statusWarn, size: 6)
            Text(name)
                .font(.caption.weight(.medium))
                .foregroundStyle(granted ? .primary : .secondary)
        }
        .padding(.horizontal, FridayStyle.Space.sm)
        .padding(.vertical, 4)

        if #available(macOS 26, *), isGlassActive {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content.background(Capsule().fill(FridayStyle.subtleFill))
        }
    }

    private var modeTitle: String {
        provider.statusTitle
    }

    private var modeSubtitle: String {
        provider.statusSubtitle
    }

    private var modeColor: Color {
        provider.isReady ? FridayStyle.statusOK : FridayStyle.statusWarn
    }

    private func addTodo() {
        guard Today.shared.add(newTodo) != nil else { return }
        newTodo = ""
    }

    private func commitEdit(_ id: String) {
        Today.shared.update(id, text: editingText)
        editingID = nil
    }

}

struct VoicePage: View {
    @State private var selectedVoice = Config.voice
    @State private var wakeWord = Config.wakeWord
    @State private var wakePhrase = Config.wakePhrase
    @State private var speechEngine = Config.speechEngine
    @FocusState private var phraseFocused: Bool
    @State private var phraseSaved = false

    private var phraseChanged: Bool {
        wakePhrase.trimmingCharacters(in: .whitespacesAndNewlines) != Config.wakePhrase
    }

    private let descriptions: [String: String] = [
        "Aoede": "Warm and natural",
        "Kore": "Clear and steady",
        "Leda": "Light and conversational",
        "Puck": "Bright and lively",
        "Charon": "Deep and calm",
        "Fenrir": "Crisp and direct",
    ]

    var body: some View {
        DashboardScroll {
            DashboardSection("Voice") {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: FridayStyle.Space.sm), GridItem(.flexible(), spacing: FridayStyle.Space.sm)],
                    spacing: FridayStyle.Space.sm
                ) {
                    ForEach(Config.voices, id: \.self) { voice in
                        let selected = selectedVoice == voice
                        Button {
                            selectedVoice = voice
                            Config.voice = voice
                        } label: {
                            HStack(spacing: FridayStyle.Space.md) {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected ? FridayStyle.accent : .secondary)
                                    .font(.system(size: 16))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(voice)
                                        .font(.body.weight(selected ? .semibold : .regular))
                                        .foregroundStyle(.primary)
                                    if let detail = descriptions[voice] {
                                        Text(detail)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(FridayStyle.Space.md)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(DashboardTileBackground(selected: selected))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            DashboardSection("Speech Recognition") {
                HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("On-device engine")
                            .font(.body.weight(.medium))
                        Text("Hears the wake word and your dictation in the edit bar. Parakeet downloads about 480 MB once and stays loaded; Apple’s needs macOS 26.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("Engine", selection: Binding(
                        get: { speechEngine },
                        set: { engine in
                            speechEngine = engine
                            Config.speechEngine = engine
                        }
                    )) {
                        ForEach(Config.SpeechEngine.allCases) { engine in
                            Text(engine.label).tag(engine)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }
            }

            DashboardSection("Wake Word") {
                HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Listen for a wake word")
                            .font(.body.weight(.medium))
                        Text("While idle, Friday listens on this Mac for the phrase below and opens a conversation. No audio leaves the Mac until she wakes.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { wakeWord },
                        set: { enabled in
                            wakeWord = enabled
                            Config.wakeWord = enabled
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                DashboardDivider()
                HStack(alignment: .center, spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Wake phrase")
                            .font(.body.weight(.medium))
                        Text("Two or more words wake her less by accident.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if phraseSaved {
                            Label("Saved. Friday now listens for “\(Config.wakePhrase)”.", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(FridayStyle.statusOK)
                        }
                    }
                    Spacer()
                    TextField("Wake phrase", text: $wakePhrase, prompt: Text(Config.defaultWakePhrase))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                        .focused($phraseFocused)
                        .onSubmit(saveWakePhrase)
                        .onChange(of: phraseFocused) { _, focused in if !focused { saveWakePhrase() } }
                        .onChange(of: wakePhrase) { _, _ in if phraseChanged { phraseSaved = false } }
                        .disabled(!wakeWord)
                    Button("Save", action: saveWakePhrase)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(!wakeWord || !phraseChanged)
                }
            }

            DashboardSection("Talk Shortcuts") {
                shortcutRow(
                    keys: "Hold right ⌥",
                    title: "Talk",
                    detail: "Speak while holding the key, then release to hear Friday’s reply. Tap to end the conversation."
                )
                DashboardDivider()
                shortcutRow(
                    keys: "Tap right ⌥",
                    title: "Write",
                    detail: "In a text field, Friday drafts, fixes or rewrites. Tap twice to open the edit bar."
                )
                DashboardDivider()
                shortcutRow(
                    keys: "Right ⌥ + Esc",
                    title: "Stop everything",
                    detail: "Ends the active voice conversation and stops whatever she is doing immediately."
                )
            }
        }
        .onAppear {
            selectedVoice = Config.voice
            wakeWord = Config.wakeWord
            wakePhrase = Config.wakePhrase
            speechEngine = Config.speechEngine
        }
        .onReceive(NotificationCenter.default.publisher(for: Config.wakeChanged)) { _ in
            wakeWord = Config.wakeWord
            speechEngine = Config.speechEngine
            if !phraseFocused { wakePhrase = Config.wakePhrase }
        }
    }

    private func saveWakePhrase() {
        guard wakePhrase.trimmingCharacters(in: .whitespacesAndNewlines) != Config.wakePhrase else { return }
        Config.wakePhrase = wakePhrase
        wakePhrase = Config.wakePhrase
        phraseSaved = true
    }

    private func shortcutRow(keys: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: FridayStyle.Space.md) {
            KeyCap(label: keys)
                .frame(width: 118, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct MemoryPage: View {
    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var coreDraft = ""
    @State private var savedCore = ""
    @State private var showSaved = false
    @State private var searchQuery = ""
    @State private var items: [Memory.Item] = []
    @State private var commits: [Memory.Commit] = []
    @State private var dreaming = false
    @State private var dreamMessage = ""
    @State private var editingID: String?
    @State private var editDraft = ""
    @State private var pendingDelete: Memory.Item?

    private var hasUnsavedCore: Bool { coreDraft != savedCore }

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
            DashboardSection("Core Memory (core.md)") {
                VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
                    TextEditor(text: $coreDraft)
                        .font(.system(.callout, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .scrollIndicators(.hidden)
                        .frame(minHeight: 120, maxHeight: 150)
                        .padding(FridayStyle.Space.xs)
                        .background(
                            RoundedRectangle(cornerRadius: FridayStyle.Radius.sm, style: .continuous)
                                .fill(editorSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: FridayStyle.Radius.sm, style: .continuous)
                                .strokeBorder(FridayStyle.border, lineWidth: 1)
                        )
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
                        DashboardDivider()
                        HStack(alignment: .top, spacing: FridayStyle.Space.md) {
                            Text(item.kind.capitalized)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(kindColor(item.kind))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(kindColor(item.kind).opacity(0.16)))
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

struct InvitesSection: View {
    @ObservedObject private var account = Account.shared
    @State private var address = ""
    @State private var sending = false
    @State private var result: (text: String, ok: Bool)?
    @State private var loadFailed = false

    var body: some View {
        DashboardSection("Invites") {
            Text(summary)
                .foregroundStyle(.secondary)
            HStack(spacing: FridayStyle.Space.sm) {
                TextField("Email address", text: $address)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(send)
                Button(sending ? "Sending…" : "Send Invite", action: send)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSend)
            }
            if let result {
                Text(result.text)
                    .font(.caption)
                    .foregroundStyle(result.ok ? FridayStyle.statusOK : FridayStyle.statusError)
            }
            if !account.sentInvites.isEmpty {
                DashboardDivider()
                ForEach(account.sentInvites) { invite in
                    HStack {
                        Text(invite.email)
                        Spacer()
                        HStack(spacing: 6) {
                            StatusDot(color: invite.joined ? FridayStyle.statusOK : FridayStyle.statusMuted)
                            Text(invite.joined ? "Joined" : "Invited")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .task {
            do {
                try await account.loadInvites()
            } catch {
                loadFailed = true
                result = (error.localizedDescription, false)
            }
        }
    }

    private var summary: String {
        guard account.invitesLoaded else { return loadFailed ? "Couldn’t load invites" : "Loading…" }
        guard let left = account.invitesLeft else { return "Unlimited invites" }
        return left == 1 ? "1 invite left" : "\(left) invites left"
    }

    private var canSend: Bool {
        account.invitesLoaded && account.invitesLeft != 0 && !sending && address.contains("@")
    }

    private func send() {
        guard canSend else { return }
        let invitee = address.trimmingCharacters(in: .whitespacesAndNewlines)
        sending = true
        result = nil
        Task {
            do {
                try await account.sendInvite(invitee)
                result = ("Invite sent to \(invitee)", true)
                address = ""
            } catch {
                result = (error.localizedDescription, false)
            }
            sending = false
        }
    }
}

struct CloudContextSection: View {
    @ObservedObject private var cloud = CloudContext.shared
    @State private var name = ""
    @State private var write = false
    @State private var created: String?
    @State private var creating = false
    @State private var problem: String?
    @State private var confirmingEnable = false
    @State private var confirmingDisable = false
    @AppStorage("relayAutomatic") private var relayAutomatic = false

    var body: some View {
        DashboardSection("Cloud Context") {
            HStack(spacing: FridayStyle.Space.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Share context with Friday Cloud")
                        .font(.body.weight(.medium))
                    Text(cloud.statusText)
                        .font(.caption)
                        .foregroundStyle(cloud.failure == nil ? Color.secondary : FridayStyle.statusError)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { cloud.enabled },
                    set: { want in
                        if want {
                            confirmingEnable = true
                        } else {
                            confirmingDisable = true
                        }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }
            if cloud.enabled {
                DashboardDivider()
                HStack(spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Run tasks from your iPhone automatically")
                            .font(.body.weight(.medium))
                        Text("On: runs phone tasks and screen control right away. Off: asks before running on this Mac.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $relayAutomatic).labelsHidden().toggleStyle(.switch)
                }
                DashboardDivider()
                HStack(spacing: FridayStyle.Space.sm) {
                    TextField("Agent name", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(create)
                    Toggle("Can write", isOn: $write)
                    Button(creating ? "Creating…" : "Create Token", action: create)
                        .buttonStyle(.borderedProminent)
                        .disabled(creating || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let problem {
                    Text(problem)
                        .font(.caption)
                        .foregroundStyle(FridayStyle.statusError)
                }
                if let created {
                    let command = cloud.setupCommand(created)
                    VStack(alignment: .leading, spacing: FridayStyle.Space.xs) {
                        Text("Shown once. Add it to Claude Code:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(alignment: .top) {
                            Text(command)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(command, forType: .string)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                ForEach(cloud.tokens) { token in
                    HStack {
                        Text(token.name)
                        Text(token.write ? "read + write" : "read")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Revoke") { Task { await cloud.revoke(token.id) } }
                            .buttonStyle(.bordered)
                    }
                }
                if !cloud.audit.isEmpty {
                    DashboardDivider()
                    ForEach(cloud.audit) { event in
                        HStack {
                            Text(event.client)
                            Text(event.tool)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let at = event.at {
                                Text(at.formatted(.relative(presentation: .named)))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .task(id: cloud.enabled) {
            if cloud.enabled { await cloud.loadAccess() }
        }
        .sheet(isPresented: $confirmingEnable) {
            CloudContextConfirmSheet { cloud.setEnabled(true) }
        }
        .alert("Turn off Cloud Context?", isPresented: $confirmingDisable) {
            Button("Cancel", role: .cancel) {}
            Button("Turn Off & Erase", role: .destructive) {
                cloud.setEnabled(false)
            }
        } message: {
            Text("This deletes your encrypted cloud vault, stops iPhone sync, and revokes all agent tokens.")
        }
    }

    private func create() {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, !creating else { return }
        creating = true
        problem = nil
        Task {
            do {
                created = try await cloud.createToken(name: label, write: write)
                name = ""
            } catch {
                problem = error.localizedDescription
            }
            creating = false
        }
    }
}

struct AccountPage: View {
    @ObservedObject private var account = Account.shared
    @ObservedObject private var provider = Provider.shared
    @State private var gatewayInput = Config.customGatewayURL
    @State private var firebaseInput = Config.customFirebaseAPIKey
    @State private var gatewayExpanded = Config.usingCustomGateway
    @State private var modelsExpanded = false
    @State private var gatewayStatus: String?
    @State private var testing = false
    @State private var testStatus: (ok: Bool, text: String)?

    private var gatewayDirty: Bool {
        gatewayInput.trimmingCharacters(in: .whitespacesAndNewlines) != Config.customGatewayURL ||
        firebaseInput.trimmingCharacters(in: .whitespacesAndNewlines) != Config.customFirebaseAPIKey
    }

    var body: some View {
        DashboardScroll {
            DashboardSection("Model Provider") {
                HStack(spacing: FridayStyle.Space.md) {
                    Picker("Provider", selection: $provider.settings.backend) {
                        ForEach(Provider.Backend.allCases) { backend in
                            Text(backend.title).tag(backend)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 200)
                    .onChange(of: provider.settings.backend) { _, _ in testStatus = nil }

                    Spacer()

                    Button {
                        runTest()
                    } label: {
                        if testing {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Test")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(testing || !provider.isReady)
                }

                HStack(spacing: 6) {
                    StatusDot(color: provider.isReady ? FridayStyle.statusOK : FridayStyle.statusWarn)
                    Text(provider.statusSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let testStatus {
                    Text(testStatus.text)
                        .font(.caption)
                        .foregroundStyle(testStatus.ok ? FridayStyle.statusOK : FridayStyle.statusError)
                }

                DashboardDivider()

                if provider.backend == .cloud {
                    cloudControls
                } else {
                    byokControls
                }
            }

            MobileAppSection()

            if account.isSignedIn && !account.waitlisted {
                CloudContextSection()
                InvitesSection()
            }
        }
    }

    @ViewBuilder
    private var cloudControls: some View {
        if account.isSignedIn {
            HStack(spacing: FridayStyle.Space.md) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(FridayStyle.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.email ?? "Signed in")
                        .font(.headline)
                    Text(account.usageText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if account.waitlisted {
                    Button("Use own key") { provider.settings.backend = .gemini }
                        .buttonStyle(.borderedProminent)
                    Button("Check again") { account.checkAccess() }
                        .buttonStyle(.bordered)
                }
                Button("Sign Out") { account.signOut() }
                    .buttonStyle(.bordered)
            }
        } else {
            HStack(spacing: FridayStyle.Space.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Config.usingCustomGateway ? "Custom Friday Gateway" : "Friday Cloud")
                        .font(.headline)
                    Text(account.usageText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Sign in") { account.signIn() }
                    .buttonStyle(.borderedProminent)
            }
        }

        DashboardDivider()

        DisclosureGroup("Self-hosted Gateway", isExpanded: $gatewayExpanded) {
            VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
                Text("Point Friday at your own gateway deployment, or leave blank for Friday Cloud.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TextField(Config.defaultGatewayURL, text: $gatewayInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())

                TextField("Firebase API key (optional)", text: $firebaseInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())

                HStack(spacing: FridayStyle.Space.sm) {
                    Button("Save Gateway") { saveGateway() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!gatewayDirty)

                    if Config.usingCustomGateway || !Config.customFirebaseAPIKey.isEmpty {
                        Button("Reset to Friday Cloud") {
                            gatewayInput = ""
                            firebaseInput = ""
                            Config.customGatewayURL = ""
                            Config.customFirebaseAPIKey = ""
                            gatewayStatus = "Reset to Friday Cloud."
                        }
                        .buttonStyle(.bordered)
                    }

                    if let gatewayStatus {
                        Text(gatewayStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.top, FridayStyle.Space.xs)
        }
        .font(.callout.weight(.medium))
    }

    @ViewBuilder
    private var byokControls: some View {
        VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
            Text(provider.backend.keyHint)
                .font(.caption)
                .foregroundStyle(.secondary)

            if provider.backend == .gemini {
                labeledField("Gemini API Key") {
                    SecureField(provider.backend.keyPlaceholder, text: $provider.settings.geminiKey)
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                }
            } else {
                if provider.backend == .custom {
                    labeledField("Base URL") {
                        TextField("https://api.example.com/v1", text: $provider.settings.baseURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.body.monospaced())
                    }
                }

                labeledField("\(provider.backend.title) API Key") {
                    SecureField(provider.backend.keyPlaceholder, text: $provider.settings.textKey)
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                }

                HStack(spacing: FridayStyle.Space.md) {
                    labeledField("Chat Model") {
                        TextField(provider.backend.defaultChatModel.isEmpty ? "model-id" : provider.backend.defaultChatModel,
                                  text: $provider.settings.chatModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.body.monospaced())
                    }
                    labeledField("Fast Model") {
                        TextField(provider.backend.defaultFastModel.isEmpty ? "Optional" : provider.backend.defaultFastModel,
                                  text: $provider.settings.fastModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.body.monospaced())
                    }
                }

                DashboardDivider()

                labeledField("Gemini API Key (optional — voice & screen control)") {
                    SecureField("AIza...", text: $provider.settings.geminiKey)
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                }
            }

            if provider.backend == .gemini {
                DisclosureGroup("Model Overrides", isExpanded: $modelsExpanded) {
                    VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
                        labeledField("Chat / Worker Model") {
                            TextField(Config.workerModel, text: $provider.settings.chatModel)
                                .textFieldStyle(.roundedBorder)
                                .font(.body.monospaced())
                        }
                        labeledField("Fast / Writer / Memory Model") {
                            TextField(Config.memoryModel, text: $provider.settings.fastModel)
                                .textFieldStyle(.roundedBorder)
                                .font(.body.monospaced())
                        }
                        labeledField("Live Voice Model") {
                            TextField(Config.liveModel, text: $provider.settings.liveModel)
                                .textFieldStyle(.roundedBorder)
                                .font(.body.monospaced())
                        }
                    }
                    .padding(.top, FridayStyle.Space.xs)
                }
                .font(.callout.weight(.medium))
            }
        }
    }

    private func labeledField<Field: View>(_ label: String, @ViewBuilder field: () -> Field) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            field()
        }
    }

    private func saveGateway() {
        let trimmed = gatewayInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, Config.validServiceURL(trimmed) == nil {
            gatewayStatus = "Enter an https:// URL (or http://localhost / 127.0.0.1)."
            return
        }
        Config.customGatewayURL = trimmed
        Config.customFirebaseAPIKey = firebaseInput.trimmingCharacters(in: .whitespacesAndNewlines)
        gatewayStatus = trimmed.isEmpty ? "Using Friday Cloud." : "Gateway saved."
        testStatus = nil
    }

    private func runTest() {
        testing = true
        testStatus = nil
        Task {
            do {
                let message = try await provider.testConnection()
                testStatus = (true, message)
            } catch {
                testStatus = (false, error.localizedDescription)
            }
            testing = false
        }
    }
}
