import FridayChat
import SwiftUI

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum FridayVoice: String, CaseIterable, Identifiable {
    case aoede = "Aoede"
    case kore = "Kore"
    case leda = "Leda"
    case puck = "Puck"
    case charon = "Charon"
    case fenrir = "Fenrir"

    var id: String { rawValue }
    var detail: String {
        switch self {
        case .aoede: "Warm and natural"
        case .kore: "Clear and steady"
        case .leda: "Soft and calm"
        case .puck: "Bright and lively"
        case .charon: "Deep and calm"
        case .fenrir: "Crisp and direct"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var session: Session
    @ObservedObject var engine: ChatEngine
    let onOpenContext: () -> Void
    let startOnArchived: Bool

    @AppStorage("appearance") private var appearance = AppAppearance.system.rawValue
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @AppStorage("voice") private var voice = FridayVoice.aoede.rawValue
    @AppStorage("customInstructions") private var customInstructions = ""
    @State private var confirmingSignOut = false
    @State private var path: [String] = []
    @Environment(\.dismiss) private var dismiss

    init(session: Session, engine: ChatEngine, onOpenContext: @escaping () -> Void, startOnArchived: Bool = false) {
        self.session = session
        self.engine = engine
        self.onOpenContext = onOpenContext
        self.startOnArchived = startOnArchived
    }

    private var archivedCount: Int {
        let items = engine.archived.isEmpty ? engine.summaries.filter(\.archived) : engine.archived
        return items.count
    }

    private var displayEmail: String {
        if let email = session.email, !email.isEmpty { return email }
        #if DEBUG
        if SampleScreen.enabled { return "kristian@friday.dev" }
        #endif
        return "Signed in"
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section("Account") {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().fill(Color.accentColor.opacity(0.16))
                            Text(String(displayEmail.prefix(1)).uppercased())
                                .font(.headline.bold())
                                .foregroundStyle(Color.accentColor)
                        }
                        .frame(width: 40, height: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(displayEmail)
                                .font(.body.weight(.medium))
                            Text("Friday Cloud")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)

                    Button("Sign out", role: .destructive) {
                        confirmingSignOut = true
                    }
                }

                Section("Appearance") {
                    Picker("Theme", selection: $appearance) {
                        ForEach(AppAppearance.allCases) { item in
                            Text(item.title).tag(item.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }

                Section("Chat & Voice") {
                    Toggle("Haptic feedback", isOn: $hapticsEnabled)

                    Picker("Voice", selection: $voice) {
                        ForEach(FridayVoice.allCases) { item in
                            Text("\(item.rawValue) — \(item.detail)").tag(item.rawValue)
                        }
                    }

                    NavigationLink(value: "instructions") {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Custom instructions")
                            Text(customInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                 ? "Off"
                                 : customInstructions.trimmingCharacters(in: .whitespacesAndNewlines))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }

                Section("Memory & History") {
                    NavigationLink(value: "archived") {
                        HStack {
                            Label("Archived chats", systemImage: "archivebox")
                            Spacer()
                            if archivedCount > 0 {
                                Text("\(archivedCount)")
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            onOpenContext()
                        }
                    } label: {
                        HStack {
                            Label {
                                Text("Context").foregroundStyle(.primary)
                            } icon: {
                                Image(systemName: "brain").foregroundStyle(Color.accentColor)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { dest in
                if dest == "instructions" {
                    CustomInstructionsView(text: $customInstructions)
                } else if dest == "archived" {
                    ArchivedChatsView(engine: engine)
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Sign out of Friday?", isPresented: $confirmingSignOut) {
                Button("Cancel", role: .cancel) {}
                Button("Sign out", role: .destructive) {
                    dismiss()
                    session.signOut()
                }
            } message: {
                Text("You can sign back in anytime to access your synced chats and Mac context.")
            }
            .onAppear {
                if startOnArchived && path.isEmpty {
                    path = ["archived"]
                }
            }
        }
    }
}

struct CustomInstructionsView: View {
    @Binding var text: String

    var body: some View {
        Form {
            Section {
                TextEditor(text: $text)
                    .frame(minHeight: 160)
            } header: {
                Text("How would you like Friday to respond?")
            } footer: {
                Text("Added to Friday's instructions on every chat from this iPhone.")
            }

            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Section {
                    Button("Clear instructions", role: .destructive) { text = "" }
                }
            }
        }
        .navigationTitle("Custom Instructions")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ArchivedChatsView: View {
    @ObservedObject var engine: ChatEngine

    private var archived: [ChatSummary] {
        engine.archived.isEmpty ? engine.summaries.filter(\.archived) : engine.archived
    }

    var body: some View {
        Group {
            if archived.isEmpty {
                ContentUnavailableView(
                    "No Archived Chats",
                    systemImage: "archivebox",
                    description: Text("Chats you archive from the sidebar appear here.")
                )
            } else {
                List {
                    ForEach(archived) { summary in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(summary.title.isEmpty ? "New chat" : summary.title)
                                    .font(.body)
                                    .lineLimit(1)
                                Text(Date(timeIntervalSince1970: summary.updated), format: .relative(presentation: .named))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Unarchive") {
                                Task { await engine.archive(summary.id, false) }
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.bordered)
                        }
                        .padding(.vertical, 2)
                        .swipeActions(edge: .trailing) {
                            Button("Delete", role: .destructive) {
                                Task { await engine.delete(summary.id) }
                            }
                            Button("Unarchive") {
                                Task { await engine.archive(summary.id, false) }
                            }
                            .tint(.accentColor)
                        }
                        .contextMenu {
                            Button("Unarchive", systemImage: "tray.and.arrow.up") {
                                Task { await engine.archive(summary.id, false) }
                            }
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                Task { await engine.delete(summary.id) }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle("Archived Chats")
        .navigationBarTitleDisplayMode(.inline)
    }
}
