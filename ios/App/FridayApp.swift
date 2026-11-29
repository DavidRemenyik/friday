import FridayChat
import PhotosUI
import SwiftUI

@main
struct FridayApp: App {
    @StateObject private var session = Session()

    var body: some Scene {
        WindowGroup {
            Group {
                if session.signedIn {
                    HomeView(session: session)
                } else {
                    SignInView(session: session)
                }
            }
            .onOpenURL { session.handle($0) }
        }
    }
}

struct SignInView: View {
    @ObservedObject var session: Session

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image("Mark").resizable().scaledToFit().frame(width: 96, height: 96).clipShape(RoundedRectangle(cornerRadius: 22))
            Text("Friday").font(.largeTitle.bold())
            Text("Your Mac's memory, on your phone.").foregroundStyle(.secondary)
            Spacer()
            if let failure = session.failure {
                Text(failure).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
            }
            Button(action: session.signIn) {
                Text("Sign in").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(24)
    }
}

struct HomeView: View {
    @ObservedObject var session: Session
    @StateObject private var engine: ChatEngine
    @State private var column = NavigationSplitViewColumn.detail
    @State private var contextPresented = ContextTab.launch != nil
    @Environment(\.scenePhase) private var phase

    init(session: Session) {
        self.session = session
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("chats")
        _engine = StateObject(wrappedValue: ChatEngine(account: session.tokens, folder: folder) {
            let date = Date().formatted(date: .complete, time: .shortened)
            return """
                You are Friday, the user's assistant, on their iPhone. You share one memory with Friday on their Mac: use your tools to read \
                what they saved, their Today list, what they did on the Mac, their days, their wiki and their profile, and to save new notes. \
                Look things up before you say you do not know something about them. You cannot control the Mac from here.
                Answer in the language the user writes in. Be short and direct, and use markdown when it makes the answer easier to read.
                It is \(date).
                """
        })
    }

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            ChatListView(engine: engine) { column = .detail }
                .navigationTitle("Friday")
                .toolbar {
                    ToolbarItem(placement: .bottomBar) {
                        Menu(session.email ?? "Account") {
                            Button("Sign out", role: .destructive, action: session.signOut)
                        }
                    }
                    ToolbarItem(placement: .bottomBar) {
                        Button("Context", systemImage: "brain") { contextPresented = true }
                    }
                }
        } detail: {
            ChatScreen(engine: engine, waitlisted: session.waitlisted)
        }
        .sheet(isPresented: $contextPresented) {
            ContextView(account: session.tokens)
        }
        .task {
            await session.checkAccess()
            await engine.refresh()
        }
        .onChange(of: phase) {
            if phase == .active { Task { await engine.refresh() } }
        }
        .onChange(of: session.asked, initial: true) {
            guard let text = session.asked, !engine.replying else { return }
            session.asked = nil
            engine.newChat()
            engine.send(text)
            column = .detail
        }
    }
}

struct ChatScreen: View {
    @ObservedObject var engine: ChatEngine
    let waitlisted: Bool
    @State private var draft = ""
    @State private var picked: [PhotosPickerItem] = []
    @State private var images: [Data] = []
    @State private var picking = false

    var body: some View {
        VStack(spacing: 0) {
            if engine.chat.messages.isEmpty {
                Spacer()
                Text(waitlisted ? "You're on the Friday Cloud list. We'll email you when you're in." : "What's on your mind?")
                    .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(32)
                Spacer()
            } else {
                ThreadView(engine: engine)
            }
            ComposerView(text: $draft, replying: engine.replying, attachments: images.count, onAttach: { picking = true }, onSend: send,
                         onStop: engine.stop)
        }
        .navigationTitle(engine.chat.title.isEmpty ? "New chat" : engine.chat.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New chat", systemImage: "square.and.pencil", action: engine.newChat).disabled(engine.replying)
            }
        }
        .photosPicker(isPresented: $picking, selection: $picked, maxSelectionCount: 4, matching: .images)
        .onChange(of: picked) {
            Task {
                var loaded: [Data] = []
                for item in picked {
                    if let data = try? await item.loadTransferable(type: Data.self), let small = Self.shrink(data) { loaded.append(small) }
                }
                images = loaded
            }
        }
    }

    private func send() {
        engine.send(draft, images: images)
        draft = ""
        images = []
        picked = []
    }

    static func shrink(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let scale = min(1, 1280 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            .jpegData(compressionQuality: 0.8)
    }
}
