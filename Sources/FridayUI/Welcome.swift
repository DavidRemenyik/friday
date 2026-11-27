import AppKit
import SwiftUI

struct OptionKeyLesson: View {
    let palette: IslandPalette
    let reduceMotion: Bool

    private struct Step {
        let presses: [ClosedRange<Double>]
        let gesture: String
        let action: String
    }

    private static let steps = [
        Step(presses: [0.5...0.62], gesture: "Tap", action: "Writes for you"),
        Step(presses: [0.5...0.6, 0.74...0.84], gesture: "Tap twice", action: "Edit bar"),
        Step(presses: [0.5...1.7], gesture: "Hold", action: "Talk"),
    ]
    private static let stepLength = 2.4

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let cycle = Self.stepLength * Double(Self.steps.count)
            let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle)
            let index = reduceMotion ? -1 : min(Int(t / Self.stepLength), Self.steps.count - 1)
            let local = t - Double(max(index, 0)) * Self.stepLength
            let down = index >= 0 && Self.steps[index].presses.contains { $0.contains(local) }
            VStack(spacing: 14) {
                keycap(down: down)
                VStack(spacing: 4) {
                    ForEach(Self.steps.indices, id: \.self) { i in
                        row(Self.steps[i], index: i, active: i == index)
                    }
                }
                Text("Try it now")
                    .font(IslandTheme.Typography.hint)
                    .foregroundStyle(palette.textMuted)
            }
            .frame(maxWidth: .infinity)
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

    private func row(_ step: Step, index: Int, active: Bool) -> some View {
        HStack(spacing: 10) {
            glyph(index)
                .frame(width: 22)
            Text(step.gesture)
                .font(IslandTheme.Typography.rowTitle)
                .foregroundStyle(active ? palette.textPrimary : palette.textSecondary)
            Spacer()
            Text(step.action)
                .font(IslandTheme.Typography.rowTitle)
                .foregroundStyle(active ? palette.accentSystemLight : palette.textSecondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                .fill(active ? palette.surfaceRow : Color.clear)
        )
        .animation(.easeOut(duration: 0.2), value: active)
    }

    @ViewBuilder private func glyph(_ index: Int) -> some View {
        let color = palette.textSecondary
        switch index {
        case 0: Circle().fill(color).frame(width: 6, height: 6)
        case 1: HStack(spacing: 3) { ForEach(0..<2, id: \.self) { _ in Circle().fill(color).frame(width: 6, height: 6) } }
        default: Capsule().fill(color).frame(width: 18, height: 6)
        }
    }
}

@MainActor
public enum Splash {
    private static var windows: [NSWindow] = []

    public static func show(completion: @escaping () -> Void = {}) {
        guard windows.isEmpty else { return }
        let main = NSScreen.main
        for screen in NSScreen.screens {
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.level = .screenSaver
            window.ignoresMouseEvents = true
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.contentView = NSHostingView(rootView: SplashView(wordmark: screen == main))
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
    let wordmark: Bool
    @State private var dark = false
    @State private var shown = false

    var body: some View {
        ZStack {
            Color.black.opacity(dark ? 0.86 : 0)
            if wordmark {
                Text("FRIDAY")
                    .font(.system(size: 104, weight: .bold).width(.expanded))
                    .tracking(shown ? 18 : 42)
                    .foregroundStyle(.white)
                    .shadow(color: IslandTheme.Colors.accentSystemLight.opacity(shown ? 0.55 : 0), radius: 28)
                    .opacity(shown ? 1 : 0)
                    .blur(radius: shown ? 0 : 14)
                    .scaleEffect(shown ? 1 : 0.94)
            }
        }
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.easeOut(duration: 0.6)) { dark = true }
            withAnimation(.spring(duration: 1.3, bounce: 0.15).delay(0.35)) { shown = true }
        }
    }
}
