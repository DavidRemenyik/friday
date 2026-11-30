import AppIntents
import FridayChat
import PhotosUI
import SwiftUI
import WidgetKit

@main
struct FridayApp: App {
    @StateObject private var session: Session
    @AppStorage("appearance") private var appearance = AppAppearance.system.rawValue

    init() {
        Settings.mirrorDebugOverrides()
        let session = Session()
        _session = StateObject(wrappedValue: session)
        AppDependencyManager.shared.add(dependency: session)
        #if DEBUG
        if let text = Settings.debug("intentRemember") {
            Task {
                let intent = RememberIntent()
                intent.text = text
                do {
                    _ = try await intent.perform()
                    NSLog("intentRemember stored")
                } catch {
                    NSLog("intentRemember failed: \(error.localizedDescription)")
                }
            }
        }
        #endif
    }

    private var colorScheme: ColorScheme? {
        #if DEBUG
        if let forced = Settings.debug("appearance").flatMap(AppAppearance.init(rawValue:)) {
            return forced.colorScheme
        }
        if SampleScreen.current == .darkShowcase { return .dark }
        #endif
        return AppAppearance(rawValue: appearance)?.colorScheme
    }

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if Settings.debug("widgetPreview") == "YES" {
                    WidgetPreview()
                } else if session.signedIn || SampleScreen.enabled {
                    HomeView(session: session)
                } else {
                    SignInView(session: session)
                }
                #else
                if session.signedIn {
                    HomeView(session: session)
                } else {
                    SignInView(session: session)
                }
                #endif
            }
            .tint(ChatTheme.mint)
            .preferredColorScheme(colorScheme)
            .onOpenURL { session.handle($0) }
        }
    }
}

struct SignInView: View {
    @ObservedObject var session: Session
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            FridayLivingBackdrop(active: true)
            VStack(spacing: 20) {
                Spacer()
                FridayFace(
                    inputs: FaceInputs(phase: .idle, awake: true),
                    isLight: false,
                    reduceMotion: reduceMotion,
                    animated: true,
                    avatarOverride: .classic,
                    tintOverride: ChatTheme.brandMint,
                    inkOverride: Color(red: 0.03, green: 0.06, blue: 0.045)
                )
                .frame(width: 96, height: 60)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(ChatTheme.eyeHousing, in: Capsule())
                .overlay(Capsule().strokeBorder(ChatTheme.hairlineStrong, lineWidth: 1))

                Text("Friday")
                    .font(ChatTheme.doto(size: 36, weight: 800))
                    .foregroundStyle(ChatTheme.inkPrimary)
                Text("Your Mac's memory, on your phone.")
                    .foregroundStyle(ChatTheme.inkSecondary)
                Spacer()
                if let failure = session.failure {
                    Text(failure).font(.footnote).foregroundStyle(ChatTheme.danger).multilineTextAlignment(.center)
                }
                Button(action: session.signIn) {
                    Text("Sign in")
                        .font(.headline)
                        .foregroundStyle(ChatTheme.onMint(colorScheme))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(ChatTheme.mint(colorScheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(24)
        }
    }
}

struct HomeView: View {
    @ObservedObject var session: Session
    @StateObject private var engine: ChatEngine
    @State private var drawerOpen: Bool
    @State private var contextPresented = ContextTab.launch != nil
    @State private var settingsPresented: Bool
    @State private var settingsOnArchived: Bool
    @Environment(\.scenePhase) private var phase
    private let initialChatID: String?
    private let initialDrawerSearch: String

    init(session: Session) {
        self.session = session
        #if DEBUG
        let screen = SampleScreen.current
        let isSample = SampleScreen.enabled
        let folder: URL
        if isSample {
            folder = SampleData.folder()
            initialChatID = SampleData.seed(into: folder, screen: screen)
        } else {
            folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("chats")
            initialChatID = nil
        }
        _drawerOpen = State(initialValue: screen == .drawer || screen == .emptyDrawer || screen == .search)
        _settingsPresented = State(initialValue: screen == .settings || screen == .archived)
        _settingsOnArchived = State(initialValue: screen == .archived)
        initialDrawerSearch = screen == .search ? "Swift" : ""
        #else
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("chats")
        initialChatID = nil
        _drawerOpen = State(initialValue: false)
        _settingsPresented = State(initialValue: false)
        _settingsOnArchived = State(initialValue: false)
        initialDrawerSearch = ""
        #endif

        _engine = StateObject(wrappedValue: ChatEngine(account: session.tokens, folder: folder) {
            let date = Date().formatted(date: .complete, time: .shortened)
            let custom = (UserDefaults.standard.string(forKey: "customInstructions") ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            var prompt = """
                You are Friday, the user's assistant, on their iPhone. You share one memory with Friday on their Mac: use your tools to read \
                what they saved, their Today list, what they did on the Mac and their days, and to save new notes. \
                Look things up before you say you do not know something about them. \
                When the user asks you to do something on their Mac (open apps, run commands, check files, or control the screen), call friday_mac_task with one complete instruction so Friday on their Mac handles it.
                Answer in the language the user writes in. Be short and direct, and use markdown when it makes the answer easier to read.
                It is \(date).
                """
            if !custom.isEmpty {
                prompt += "\n\nUser's custom instructions:\n\(custom)"
            }
            return prompt
        })
    }

    var body: some View {
        DrawerContainer(isOpen: $drawerOpen) {
            NavigationStack {
                ChatScreen(engine: engine, waitlisted: session.waitlisted, session: session, drawerOpen: drawerOpen) {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                        drawerOpen.toggle()
                    }
                }
            }
        } drawer: {
            HistoryDrawerView(
                engine: engine,
                session: session,
                isOpen: $drawerOpen,
                initialSearch: initialDrawerSearch,
                onOpenContext: { contextPresented = true },
                onOpenSettings: {
                    settingsOnArchived = false
                    settingsPresented = true
                }
            )
        }
        .sheet(isPresented: $contextPresented) {
            ContextView(account: session.tokens)
        }
        .sheet(isPresented: $settingsPresented) {
            SettingsView(
                session: session,
                engine: engine,
                onOpenContext: { contextPresented = true },
                startOnArchived: settingsOnArchived
            )
        }
        .task {
            if let initialChatID {
                await engine.open(initialChatID)
                return
            }
            #if DEBUG
            if SampleScreen.enabled { return }
            #endif
            await session.checkAccess()
            await engine.refresh()
        }
        .onChange(of: phase) {
            if phase == .active {
                sendShared()
                #if DEBUG
                if SampleScreen.enabled { return }
                #endif
                Task { await engine.refresh() }
            }
        }
        .onChange(of: engine.replying, initial: true) { sendShared() }
        .onChange(of: session.asked, initial: true) {
            guard let text = session.asked, !engine.replying else { return }
            session.asked = nil
            engine.newChat()
            engine.send(text)
            drawerOpen = false
        }
    }

    private func sendShared() {
        guard phase == .active, !engine.replying, let item = Handoff.take() else { return }
        engine.newChat()
        engine.send(item.text, images: item.images)
        drawerOpen = false
    }
}

struct ChatScreen: View {
    @ObservedObject var engine: ChatEngine
    let waitlisted: Bool
    let session: Session
    let drawerOpen: Bool
    let onToggleDrawer: () -> Void

    @State private var talking = Settings.debug("voice") == "YES"
    @State private var draft = ""
    @State private var composerFocused = false
    @State private var sendPulse = 0
    @State private var picked: [PhotosPickerItem] = []
    @State private var images: [Data] = []
    @State private var files: [ChatFile] = []
    @State private var pickingPhotos = false
    @State private var pickingCamera = false
    @State private var pickingFiles = false
    @State private var editSheetPreview = false
    @StateObject private var dictation = SpeechDictation()

    private var defaultThoughtExpanded: Bool {
        #if DEBUG
        SampleScreen.current == .thoughtExpanded
        #else
        false
        #endif
    }

    private var defaultSourcesOpen: Bool {
        #if DEBUG
        SampleScreen.current == .sourcesSheet
        #else
        false
        #endif
    }

    private var isStreamingSample: Bool {
        #if DEBUG
        SampleScreen.current == .streaming
        #else
        false
        #endif
    }

    private var activeReplying: Bool {
        engine.replying || isStreamingSample
    }

    private var titleEyeInputs: FaceInputs {
        if activeReplying {
            if engine.action.localizedCaseInsensitiveContains("search") {
                return FaceInputs(phase: .searching, startAwake: true)
            }
            return FaceInputs(phase: .speaking, startAwake: true, speechBounce: true)
        }
        if engine.failure != nil {
            return FaceInputs(phase: .error, startAwake: true)
        }
        return FaceInputs(phase: .idle, awake: true, startAwake: true)
    }

    var body: some View {
        ZStack {
            if engine.chat.messages.isEmpty {
                FridayLivingBackdrop(active: !drawerOpen, pulse: sendPulse)
            } else {
                ChatTheme.background.ignoresSafeArea()
            }

            VStack(spacing: 0) {
                if engine.chat.messages.isEmpty {
                    EmptySuggestionsView(
                        waitlisted: waitlisted,
                        draft: draft,
                        composerFocused: composerFocused
                    ) { prompt in
                        sendPulse += 1
                        engine.send(prompt)
                    }
                } else {
                    ThreadView(
                        engine: engine,
                        defaultThoughtExpanded: defaultThoughtExpanded,
                        defaultSourcesOpen: defaultSourcesOpen,
                        streamingPreview: isStreamingSample
                    )
                }

                if let dictationError = dictation.failure {
                    Text(dictationError)
                        .font(.caption)
                        .foregroundStyle(ChatTheme.danger)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 4)
                }

                ComposerView(
                    text: $draft,
                    replying: activeReplying,
                    images: $images,
                    files: $files,
                    dictating: dictation.recording,
                    onCamera: { pickingCamera = true },
                    onPhotos: { pickingPhotos = true },
                    onFiles: { pickingFiles = true },
                    onDictate: {
                        dictation.toggle(currentText: draft) { updated in
                            draft = updated
                        }
                    },
                    onVoice: { talking = true },
                    onFocusChange: { composerFocused = $0 },
                    onSend: send,
                    onStop: engine.stop
                )
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 24, coordinateSpace: .global).onEnded { value in
                let vertical = abs(value.translation.height) > abs(value.translation.width) * 1.5
                let bottom = (UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.bounds.height ?? 0) - 200
                if vertical && value.translation.height > 40 {
                    NotificationCenter.default.post(name: ComposerView.focus, object: false)
                } else if vertical && value.translation.height < -40 && value.startLocation.y > bottom {
                    NotificationCenter.default.post(name: ComposerView.focus, object: true)
                }
            }
        )
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: onToggleDrawer) {
                    Image(systemName: "line.3.horizontal")
                        .font(.body.weight(.medium))
                        .foregroundStyle(ChatTheme.inkPrimary)
                }
                .accessibilityLabel("History")
                .accessibilityIdentifier("drawer-button")
            }

            ToolbarItem(placement: .principal) {
                Menu {
                    ForEach(ChatMode.allCases, id: \.self) { mode in
                        Button {
                            ChatHaptics.tap()
                            engine.mode = mode
                        } label: {
                            Text(mode.title)
                            Text(mode.detail)
                            if engine.mode == mode {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        FridayEyeBadge(
                            inputs: titleEyeInputs,
                            width: 28,
                            height: 17,
                            animated: activeReplying,
                            glow: activeReplying
                        )
                        Text("Friday")
                            .font(ChatTheme.doto(size: 16, weight: 800))
                            .foregroundStyle(ChatTheme.inkPrimary)
                        Text(engine.mode.title)
                            .font(ChatTheme.doto(size: 12.5, weight: 800))
                            .foregroundStyle(ChatTheme.mint)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(ChatTheme.inkSecondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .fridayGlass(in: Capsule(), interactive: true)
                    .contentShape(Capsule())
                }
                .accessibilityIdentifier("model-picker")
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    ChatHaptics.tap()
                    engine.newChat()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.body.weight(.medium))
                        .foregroundStyle(ChatTheme.inkPrimary)
                }
                .disabled(engine.replying)
                .accessibilityLabel("New chat")
            }
        }
        .fullScreenCover(isPresented: $talking) {
            VoiceScreen(account: session.tokens, engine: engine)
        }
        .sheet(isPresented: $pickingCamera) {
            CameraPicker { data in
                images.append(data)
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $editSheetPreview) {
            if let userMsg = engine.chat.messages.first(where: { $0.role == .user }) {
                EditMessageSheet(initialText: userMsg.text) { updated in
                    engine.edit(userMsg.id, to: updated)
                }
            }
        }
        .photosPicker(isPresented: $pickingPhotos, selection: $picked, maxSelectionCount: 4, matching: .images)
        .fileImporter(isPresented: $pickingFiles, allowedContentTypes: FileAttachmentLoader.allowedTypes, allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                let loaded = FileAttachmentLoader.load(urls: urls)
                images.append(contentsOf: loaded.images)
                files.append(contentsOf: loaded.files)
            }
        }
        .onChange(of: picked) {
            Task {
                var loaded: [Data] = []
                for item in picked {
                    if let data = try? await item.loadTransferable(type: Data.self), let small = Handoff.shrink(data) {
                        loaded.append(small)
                    }
                }
                images.append(contentsOf: loaded)
                picked = []
            }
        }
        .onChange(of: session.wantsVoice, initial: true) {
            guard session.wantsVoice else { return }
            session.wantsVoice = false
            talking = true
        }
        .onAppear {
            #if DEBUG
            if SampleScreen.current == .typing && draft.isEmpty {
                draft = "Summarize today's Mac work and draft my status note"
                composerFocused = true
            }
            if SampleScreen.current == .composerAttachments && images.isEmpty && files.isEmpty {
                let sample = SampleData.sampleAttachments()
                images = sample.images
                files = sample.files
                draft = "Summarize the architecture spec and review this sketch."
            }
            if SampleScreen.current == .editSheet {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    editSheetPreview = true
                }
            }
            #endif
        }
    }

    private func send() {
        dictation.stop()
        sendPulse += 1
        engine.send(draft, images: images, files: files)
        draft = ""
        images = []
        files = []
        picked = []
    }
}

#if DEBUG
struct WidgetPreview: View {
    @State private var entry: TodayEntry?

    var body: some View {
        VStack(spacing: 24) {
            if let entry {
                tile(entry, .systemSmall, width: 170)
                tile(entry, .systemMedium, width: 364)
                tile(TodayEntry(date: .now, state: .signedOut), .systemSmall, width: 170)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
        .task { entry = await TodayEntry.load() }
    }

    private func tile(_ entry: TodayEntry, _ family: WidgetFamily, width: CGFloat) -> some View {
        TodayWidgetView(entry: entry, family: family).padding(16).frame(width: width, height: 170)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
    }
}
#endif
