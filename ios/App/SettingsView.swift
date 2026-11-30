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
    @AppStorage(FaceSettings.avatarKey) private var avatarRaw = EyeAvatar.classic.rawValue
    @AppStorage(FaceSettings.colorKey) private var eyeColorRaw = EyeColor.white.rawValue
    @AppStorage(FaceSettings.moodKey) private var moodRaw = FaceMood.happy.rawValue
    @State private var confirmingSignOut = false
    @State private var path: [String] = []
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    private var eyeAvatar: EyeAvatar { EyeAvatar(rawValue: avatarRaw) ?? .classic }
    private var eyeColor: EyeColor { EyeColor(rawValue: eyeColorRaw) ?? .white }
    private var faceMood: FaceMood { FaceMood(rawValue: moodRaw) ?? .happy }

    private var moodBinding: Binding<FaceMood> {
        Binding(
            get: { faceMood },
            set: { next in
                guard next != faceMood else { return }
                ChatHaptics.tap()
                moodRaw = next.rawValue
                FaceSettings.recordLocalChange(mood: next)
                Task { await session.pushPreferences() }
            }
        )
    }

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
                Section {
                    HStack(spacing: 12) {
                        FridayEyeBadge(
                            inputs: FaceInputs(phase: .idle, awake: true, startAwake: true),
                            width: 42,
                            height: 26,
                            animated: false
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(displayEmail)
                                .font(.body.weight(.medium))
                                .foregroundStyle(ChatTheme.inkPrimary)
                            Text("Friday Cloud")
                                .font(ChatTheme.doto(size: 11, weight: 700))
                                .foregroundStyle(ChatTheme.mint)
                        }
                    }
                    .padding(.vertical, 4)

                    Button("Sign out", role: .destructive) {
                        confirmingSignOut = true
                    }
                } header: {
                    sectionHeader("Account")
                }
                .listRowBackground(ChatTheme.surfaceSubtle)

                Section {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 8) {
                            ForEach(EyeAvatar.allCases) { avatar in
                                avatarTile(avatar)
                            }
                        }

                        Divider()

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Eye & app color")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(ChatTheme.inkPrimary)
                            HStack(spacing: 0) {
                                ForEach(EyeColor.allCases) { color in
                                    colorSwatch(color)
                                        .frame(maxWidth: .infinity)
                                }
                            }
                        }

                        Divider()

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Mood")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(ChatTheme.inkPrimary)
                            Picker("Mood", selection: moodBinding) {
                                ForEach(FaceMood.allCases) { mood in
                                    Text(mood.label).tag(mood)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                    }
                    .padding(.vertical, 6)
                } header: {
                    sectionHeader("Friday Eyes")
                } footer: {
                    Text("Synced automatically with Friday on your Mac.")
                }
                .listRowBackground(ChatTheme.surfaceSubtle)

                Section {
                    Picker("Theme", selection: $appearance) {
                        ForEach(AppAppearance.allCases) { item in
                            Text(item.title).tag(item.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                } header: {
                    sectionHeader("Appearance")
                }
                .listRowBackground(ChatTheme.surfaceSubtle)

                Section {
                    Toggle("Haptic feedback", isOn: $hapticsEnabled)
                        .tint(ChatTheme.mint)

                    Picker("Voice", selection: $voice) {
                        ForEach(FridayVoice.allCases) { item in
                            Text("\(item.rawValue) — \(item.detail)").tag(item.rawValue)
                        }
                    }

                    NavigationLink(value: "instructions") {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Custom instructions")
                                .foregroundStyle(ChatTheme.inkPrimary)
                            Text(customInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                 ? "Off"
                                 : customInstructions.trimmingCharacters(in: .whitespacesAndNewlines))
                                .font(.caption)
                                .foregroundStyle(ChatTheme.inkSecondary)
                                .lineLimit(1)
                        }
                    }
                } header: {
                    sectionHeader("Chat & Voice")
                }
                .listRowBackground(ChatTheme.surfaceSubtle)

                Section {
                    NavigationLink(value: "archived") {
                        HStack {
                            Label("Archived chats", systemImage: "archivebox")
                                .foregroundStyle(ChatTheme.inkPrimary)
                            Spacer()
                            if archivedCount > 0 {
                                Text("\(archivedCount)")
                                    .font(ChatTheme.doto(size: 12, weight: 700))
                                    .foregroundStyle(ChatTheme.mint)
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
                                Text("Context").foregroundStyle(ChatTheme.inkPrimary)
                            } icon: {
                                Image(systemName: "brain").foregroundStyle(ChatTheme.mint)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(ChatTheme.inkMuted)
                        }
                    }
                } header: {
                    sectionHeader("Memory & History")
                }
                .listRowBackground(ChatTheme.surfaceSubtle)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(ChatTheme.background.ignoresSafeArea())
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
                        .foregroundStyle(ChatTheme.mint)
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
            .task {
                #if DEBUG
                if SampleScreen.enabled { return }
                #endif
                await session.syncPreferences()
            }
        }
        .tint(ChatTheme.mint)
    }

    private func avatarTile(_ avatar: EyeAvatar) -> some View {
        let selected = avatar == eyeAvatar
        let accent = ChatTheme.mint(colorScheme, color: eyeColor)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button {
            guard avatar != eyeAvatar else { return }
            ChatHaptics.tap()
            avatarRaw = avatar.rawValue
            FaceSettings.recordLocalChange(avatar: avatar)
            Task { await session.pushPreferences() }
        } label: {
            VStack(spacing: 5) {
                FridayFacePreview(avatar: avatar, color: eyeColor, mood: faceMood)
                    .frame(height: 44)
                    .frame(maxWidth: .infinity)
                    .background(shape.fill(ChatTheme.eyeHousing))
                    .overlay(
                        shape.strokeBorder(
                            selected ? accent : ChatTheme.hairline(colorScheme, color: eyeColor),
                            lineWidth: selected ? 2 : 0.9
                        )
                    )
                Text(avatar.label)
                    .font(.caption2.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? ChatTheme.inkPrimary : ChatTheme.inkSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, minHeight: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(avatar.label) eyes")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("eye-avatar-\(avatar.rawValue)")
    }

    private func colorSwatch(_ color: EyeColor) -> some View {
        let selected = color == eyeColor
        let accent = ChatTheme.mint(colorScheme, color: eyeColor)
        return Button {
            guard color != eyeColor else { return }
            ChatHaptics.tap()
            eyeColorRaw = color.rawValue
            FaceSettings.recordLocalChange(color: color)
            Task { await session.pushPreferences() }
        } label: {
            Circle()
                .fill(color.color)
                .frame(width: 26, height: 26)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.22), lineWidth: 1))
                .padding(4)
                .overlay(Circle().strokeBorder(selected ? accent : .clear, lineWidth: 2.2))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(color.label) eye color")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("eye-color-\(color.rawValue)")
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(ChatTheme.doto(size: 13, weight: 800))
            .foregroundStyle(ChatTheme.inkSecondary)
            .textCase(nil)
    }
}

struct CustomInstructionsView: View {
    @Binding var text: String

    var body: some View {
        Form {
            Section {
                TextEditor(text: $text)
                    .frame(minHeight: 160)
                    .tint(ChatTheme.mint)
            } header: {
                Text("How would you like Friday to respond?")
                    .font(ChatTheme.doto(size: 11.5, weight: 700))
                    .textCase(nil)
            } footer: {
                Text("Added to Friday's instructions on every chat from this iPhone.")
            }
            .listRowBackground(ChatTheme.surfaceSubtle)

            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Section {
                    Button("Clear instructions", role: .destructive) { text = "" }
                }
                .listRowBackground(ChatTheme.surfaceSubtle)
            }
        }
        .scrollContentBackground(.hidden)
        .background(ChatTheme.background.ignoresSafeArea())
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
                                    .foregroundStyle(ChatTheme.inkPrimary)
                                    .lineLimit(1)
                                Text(Date(timeIntervalSince1970: summary.updated), format: .relative(presentation: .named))
                                    .font(.caption)
                                    .foregroundStyle(ChatTheme.inkSecondary)
                            }
                            Spacer()
                            Button("Unarchive") {
                                Task { await engine.archive(summary.id, false) }
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.bordered)
                            .tint(ChatTheme.mint)
                        }
                        .padding(.vertical, 2)
                        .listRowBackground(ChatTheme.surfaceSubtle)
                        .swipeActions(edge: .trailing) {
                            Button("Delete", role: .destructive) {
                                Task { await engine.delete(summary.id) }
                            }
                            Button("Unarchive") {
                                Task { await engine.archive(summary.id, false) }
                            }
                            .tint(ChatTheme.mint)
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
                .scrollContentBackground(.hidden)
            }
        }
        .background(ChatTheme.background.ignoresSafeArea())
        .navigationTitle("Archived Chats")
        .navigationBarTitleDisplayMode(.inline)
    }
}
