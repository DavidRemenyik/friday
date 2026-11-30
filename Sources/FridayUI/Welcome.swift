import AppKit
import Combine
import FridayChat
import SwiftUI

public let practiceMessage = "Hey! Still good to review the Q2 launch deck tomorrow? I’m free at 11 or 2:30 — let me know if you want me to loop in Sara too."
public let practiceDraft = "cant make 11, 230 works. yeah add sara pls and send the deck first"

@MainActor
public final class LessonWindow {
    public static let shared = LessonWindow()
    private var window: NSWindow?
    private var watch: AnyCancellable?

    public func install(state: AppState) {
        watch = state.$onboardingLesson.map { $0 != nil }.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] shown in shown ? self?.show(state) : self?.hide() }
    }

    private func show(_ state: AppState) {
        if window == nil {
            let area = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
            let size = NSSize(width: min(max(area.width * 0.5, 560), 860), height: min(max(area.height * 0.82, 560), 960))
            let created = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                   styleMask: [.titled, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            created.titlebarAppearsTransparent = true
            created.titleVisibility = .hidden
            created.title = "Friday Onboarding"
            created.isReleasedWhenClosed = false
            created.minSize = NSSize(width: 520, height: 520)
            created.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            created.contentView = NSHostingView(rootView: LessonChat(state: state))
            created.setFrame(NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height), display: false)
            FridayWindows.include(created)
            window = created
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func hide() {
        window?.close()
        window = nil
    }
}

struct LessonChat: View {
    @ObservedObject var state: AppState
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var fieldFocused: Bool
    @State private var draft = ""
    @State private var sent: [(lesson: String, text: String)] = []

    static let order = ["tap", "twice", "dictate", "hold", "wake", "stop", "circle", "draw", "drive", "appearance"].filter { $0 != "draw" || InkEngine.available }

    private enum Sender { case friday, alex, me }
    private struct Item: Identifiable {
        let id: String
        let sender: Sender
        let text: String
        var lesson: String?
    }

    private var current: String { state.onboardingLesson ?? "" }
    private var stepIndex: Int { (Self.order.firstIndex(of: current) ?? 0) + 1 }

    private func instruction(_ id: String) -> String {
        switch id {
        case "tap": return "Click the demo message field below, then tap Right Option (⌥) once. I’ll write your reply to Alex."
        case "twice": return "Double tap Right Option (⌥) to open the edit bar and tell me how to rewrite the draft (e.g. “warmer” or “shorter”)."
        case "dictate": return "Double tap Right Option (⌥) to open the edit bar, then hold Right Option (⌥) and say what to write."
        case "hold": return "Hold Right Option (⌥) anywhere and say hello. That’s push to talk: I hear you only while you hold."
        case "wake": return "Now say “\(state.wakePhrase)” and just talk. That’s free talk, no key needed."
        case "stop": return "Tap Right Option (⌥) once to stop me."
        case "circle": return "Hold Right Option (⌥), draw on anything on screen with the pointer, and ask “what is this?”"
        case "drive": return "Hold Right Option (⌥) and say “do it for me: write hello in the message field”. I’ll ask first, then take the mouse while you watch. Esc stops me."
        case "draw": return "Hold Right Option (⌥) and ask “where is the message field?” I’ll draw on your screen to show you."
        default: return "Last one: open the dashboard and make me yours."
        }
    }

    private var items: [Item] {
        var items = [Item(id: "intro", sender: .friday, text: "Hi, I’m Friday. This is a practice demo chat — nothing you write here is sent anywhere. Everything runs on the Right Option (⌥) key, to the right of the space bar, highlighted below (not the left one).")]
        for lesson in Self.order.prefix((Self.order.firstIndex(of: current) ?? 0) + 1) {
            if lesson == "tap" { items.append(Item(id: "alex", sender: .alex, text: practiceMessage)) }
            items.append(Item(id: lesson, sender: .friday, text: instruction(lesson), lesson: lesson))
            items += sent.enumerated().filter { $0.element.lesson == lesson }
                .map { Item(id: "sent-\($0.offset)", sender: .me, text: $0.element.text) }
        }
        return items
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            bubbleRow(item, first: index == 0 || items[index - 1].sender != item.sender)
                                .id(item.id)
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }
                        Color.clear
                            .frame(height: 1)
                            .id("onboarding-bottom")
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                }
                .onChange(of: items.map(\.id)) { _, _ in
                    scrollToBottom(proxy)
                }
                .onChange(of: current) { _, _ in
                    scrollToBottom(proxy)
                }
            }
            Divider()
            footer
        }
        .frame(minWidth: 520, minHeight: 520)
        .background(Color(nsColor: .windowBackgroundColor))
        .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.12), value: items.map(\.id))
        .onAppear { if current == "twice", draft.isEmpty { draft = practiceDraft } }
        .onChange(of: current) { previous, next in
            send(previous)
            if next == "twice" { draft = practiceDraft }
        }
    }

    private var header: some View {
        VStack(spacing: 5) {
            HStack(spacing: 6) {
                Text("DEMO · PRACTICE CHAT")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(0.6)
                    .foregroundStyle(FridayChatColors.accent(scheme))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(FridayChatColors.accent(scheme).opacity(0.14)))
                Text("Step \(stepIndex) of \(Self.order.count)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            FridayFace(inputs: FaceInputs(phase: state.phase.facePhase), reduceMotion: reduceMotion)
                .frame(width: 34, height: 26)
                .padding(.horizontal, 9)
                .padding(.vertical, 8)
                .background(Circle().fill(Color.black))
            Text("Friday Onboarding · Simulated messages, nothing is sent")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 26)
        .padding(.bottom, 10)
        .overlay(alignment: .topTrailing) {
            Button("Skip onboarding") { state.onboardingAction("skip-onboarding") }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.top, 14)
                .padding(.trailing, 16)
        }
    }

    private var incoming: Color {
        scheme == .dark ? Color(white: 0.17) : Color(red: 0.914, green: 0.914, blue: 0.922)
    }

    @ViewBuilder private func bubbleRow(_ item: Item, first: Bool) -> some View {
        let mine = item.sender == .me
        let active = item.lesson == current
        VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
            if first && !mine {
                Text(item.sender == .alex ? "Alex (Demo)" : "Friday")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 46)
                    .padding(.top, 8)
            }
            HStack(alignment: .bottom, spacing: 8) {
                if mine { Spacer(minLength: 80) } else { avatar(item.sender).opacity(first ? 1 : 0) }
                VStack(alignment: .leading, spacing: 10) {
                    Text(item.text)
                        .font(.system(size: 15))
                        .foregroundStyle(mine ? Color.white : Color.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if item.lesson == "appearance" && active {
                        Button("Open Appearance") { state.onboardingAction("open-appearance") }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(mine ? FridayChatColors.accent(scheme) : incoming))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(FridayChatColors.accent(scheme).opacity(active ? 0.7 : 0), lineWidth: 1.5))
                .modifier(Shake(travel: active && !reduceMotion ? CGFloat(state.lessonMisses) : 0))
                .animation(.linear(duration: 0.45), value: state.lessonMisses)
                if !mine { Spacer(minLength: 80) }
            }
            .frame(maxWidth: 680)
            if let lesson = item.lesson {
                if active {
                    Button("Skip") { state.onboardingAction("lesson-\(lesson)") }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 46)
                } else {
                    Label("Done", systemImage: "checkmark")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 46)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    @ViewBuilder private func avatar(_ sender: Sender) -> some View {
        if sender == .friday {
            FridayFace(inputs: FaceInputs(phase: .idle), reduceMotion: true)
                .frame(width: 20, height: 15)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.black))
        } else {
            Text("A")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Circle().fill(LinearGradient(colors: [Color(white: 0.62), Color(white: 0.45)], startPoint: .top, endPoint: .bottom)))
        }
    }

    private var footer: some View {
        VStack(spacing: 12) {
            KeyRow(left: state.leftOptionDown, right: state.rightOptionDown)
            HStack(spacing: 8) {
                TextField(state.lessonNeedsField && !fieldFocused ? "Click here to try the demo" : "Demo message — nothing is sent", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($fieldFocused)
                    .onSubmit { send() }
                    .padding(.leading, 14)
                    .padding(.trailing, 6)
                    .padding(.vertical, 8)
                Button { send() } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(FridayChatColors.accent(scheme))
                }
                .buttonStyle(.plain)
                .opacity(draft.isEmpty ? 0 : 1)
                .padding(.trailing, 4)
            }
            .background(Capsule(style: .continuous)
                .strokeBorder(state.lessonNeedsField && !fieldFocused ? FridayChatColors.accent(scheme) : Color.secondary.opacity(0.35),
                              lineWidth: state.lessonNeedsField && !fieldFocused ? 1.5 : 1))
            .contentShape(Capsule())
            .onTapGesture { fieldFocused = true }
            .onChange(of: fieldFocused) { _, focused in if focused { NSApp.activate(ignoringOtherApps: true) } }
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 16)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        let anim: Animation? = reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.08)
        Task { @MainActor in
            await Task.yield()
            withAnimation(anim) { proxy.scrollTo("onboarding-bottom", anchor: .bottom) }
            try? await Task.sleep(for: .milliseconds(160))
            withAnimation(anim) { proxy.scrollTo("onboarding-bottom", anchor: .bottom) }
        }
    }

    private func send(_ lesson: String? = nil) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        sent.append((lesson ?? current, text))
        draft = ""
    }
}

private struct Shake: GeometryEffect {
    var travel: CGFloat
    var animatableData: CGFloat {
        get { travel }
        set { travel = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 6 * sin(travel * .pi * 4), y: 0))
    }
}

struct KeyRow: View {
    let left: Bool
    let right: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            key("fn", width: 30)
            key("⌃", width: 30)
            key("⌥", width: 38, caption: left ? "not this one" : nil, wrong: left)
            key("⌘", width: 46)
            key("", width: 144)
            key("⌘", width: 46)
            key("⌥", width: 44, caption: "Right Option (⌥)", target: true, down: right)
            VStack(spacing: 2) {
                key("▲", width: 26, height: 14)
                HStack(spacing: 2) { key("◀", width: 26, height: 14); key("▼", width: 26, height: 14); key("▶", width: 26, height: 14) }
            }
        }
        .fixedSize()
    }

    private func key(_ glyph: String, width: CGFloat, height: CGFloat = 30, caption: String? = nil,
                     target: Bool = false, down: Bool = false, wrong: Bool = false) -> some View {
        let accent = FridayChatColors.accent(scheme)
        let tint: Color = wrong ? .red : accent
        return VStack(spacing: 3) {
            Text(glyph)
                .font(.system(size: height < 20 ? 7 : 13, weight: .medium))
                .foregroundStyle(down ? Color.white : target ? accent : wrong ? Color.red : Color.secondary)
                .frame(width: width, height: height)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(down ? accent : wrong ? Color.red.opacity(0.15) : Color.secondary.opacity(0.12)))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(tint.opacity(target || wrong ? 0.9 : 0), lineWidth: 1.5))
                .scaleEffect(down ? 0.92 : 1)
                .animation(.spring(duration: 0.15, bounce: 0.2), value: down)
            if height >= 20 {
                Text(caption ?? " ")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                    .fixedSize()
                    .frame(width: width)
            }
        }
    }
}

@MainActor
public enum Splash {
    private static var windows: [NSWindow] = []
    private static let font: Void = {
        if let url = Bundle.main.url(forResource: "Doto-latin", withExtension: "woff2") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }()

    public static func show(completion: @escaping () -> Void = {}) {
        guard windows.isEmpty else { return }
        _ = font
        for screen in NSScreen.screens {
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.level = .screenSaver
            window.ignoresMouseEvents = true
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.contentView = NSHostingView(rootView: SplashView())
            window.setFrame(screen.frame, display: false)
            window.orderFrontRegardless()
            windows.append(window)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.4) {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.8
                for window in windows { window.animator().alphaValue = 0 }
            }, completionHandler: {
                MainActor.assumeIsolated {
                    for window in windows { window.close() }
                    windows = []
                    completion()
                }
            })
        }
    }
}

private struct SplashView: View {
    @State private var dark = false
    @State private var shown = false

    var body: some View {
        ZStack {
            Color.black.opacity(dark ? 0.86 : 0)
            Text("FRIDAY")
                .font(.custom("Doto-Black", size: 120))
                .tracking(shown ? -8.4 : 24)
                .foregroundStyle(Color(white: 0.9))
                .shadow(color: Color(white: 0.9).opacity(shown ? 0.7 : 0), radius: 14)
                .opacity(shown ? 1 : 0)
                .blur(radius: shown ? 0 : 14)
                .scaleEffect(shown ? 1 : 0.94)
        }
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.easeOut(duration: 0.6)) { dark = true }
            withAnimation(.spring(duration: 1.3, bounce: 0.15).delay(0.35)) { shown = true }
        }
    }
}
