import AppKit
import SwiftUI

public let practiceMessage = "Lunch tomorrow?"

struct OptionKeyLesson: View {
    let step: String
    let palette: IslandPalette
    let reduceMotion: Bool
    let dismiss: (String) -> Void
    @FocusState private var fieldFocused: Bool

    private var needsField: Bool { step == "tap" || step == "twice" }

    private static let presses: [String: [ClosedRange<Double>]] = [
        "tap": [0.5...0.62],
        "twice": [0.5...0.6, 0.74...0.84],
        "hold": [0.5...1.7],
    ]
    private static let labels = ["tap": "Write", "twice": "Edit", "hold": "Talk"]
    private static let stepLength = 2.4

    var body: some View {
        VStack(spacing: 12) {
            if needsField && !fieldFocused {
                Text("Click the field")
                    .font(IslandTheme.Typography.rowTitle)
                    .foregroundStyle(palette.textPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .transition(.opacity)
            } else {
                animated
                    .transition(.opacity)
            }
            if needsField {
                PracticeField(palette: palette, focused: $fieldFocused)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.spring(duration: 0.35, bounce: 0.15), value: step)
        .animation(.easeOut(duration: 0.2), value: fieldFocused)
    }

    private var animated: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let local = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.stepLength)
            let down = !reduceMotion && Self.presses[step, default: []].contains { $0.contains(local) }
            VStack(spacing: 12) {
                keycap(down: down)
                row(step)
            }
        }
    }

    private func keycap(down: Bool) -> some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.white.opacity(down ? 0.24 : 0.11))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(down ? palette.accentSystemLight.opacity(0.8) : palette.rimSubtle, lineWidth: 1)
                )
                .shadow(color: palette.accentSystemLight.opacity(down ? 0.45 : 0), radius: 10)
            Text("⌥")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(palette.textPrimary)
                .padding(.top, 7)
                .padding(.trailing, 9)
            Text("option")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.bottom, 7)
                .padding(.trailing, 9)
        }
        .frame(width: 78, height: 58)
        .scaleEffect(down ? 0.93 : 1)
        .offset(y: down ? 2 : 0)
        .animation(.spring(duration: 0.12, bounce: 0.2), value: down)
    }

    private func row(_ id: String) -> some View {
        Button { dismiss(id) } label: {
            HStack(spacing: 12) {
                glyph(id)
                    .frame(width: 22)
                Text(Self.labels[id] ?? id)
                    .font(IslandTheme.Typography.rowTitle)
                    .foregroundStyle(palette.textPrimary)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                    .fill(palette.surfaceRow)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func glyph(_ id: String) -> some View {
        let color = palette.textSecondary
        switch id {
        case "tap": Circle().fill(color).frame(width: 6, height: 6)
        case "twice": HStack(spacing: 3) { ForEach(0..<2, id: \.self) { _ in Circle().fill(color).frame(width: 6, height: 6) } }
        default: Capsule().fill(color).frame(width: 18, height: 6)
        }
    }
}

private struct PracticeField: View {
    let palette: IslandPalette
    var focused: FocusState<Bool>.Binding
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(practiceMessage)
                .font(IslandTheme.Typography.rowTitle)
                .foregroundStyle(palette.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule(style: .continuous).fill(palette.surfaceRow))
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(IslandTheme.Typography.rowTitle)
                .foregroundStyle(palette.textPrimary)
                .focused(focused)
                .padding(.leading, 10)
                .padding(.trailing, 28)
                .padding(.vertical, 7)
                .overlay(alignment: .trailing) {
                    Text("⌥")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(focused.wrappedValue ? palette.accentSystemLight : palette.textMuted)
                        .padding(.trailing, 10)
                }
                .background(
                    RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                        .strokeBorder(focused.wrappedValue ? palette.accentSystemLight.opacity(0.8) : palette.textSecondary, lineWidth: 1)
                )
                .contentShape(Rectangle())
                .onTapGesture { focused.wrappedValue = true }
                .onChange(of: focused.wrappedValue) { _, isFocused in
                    if isFocused { NSApp.activate(ignoringOtherApps: true) }
                }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
