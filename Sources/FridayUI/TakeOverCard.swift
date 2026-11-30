import AppKit
import FridayChat
import SwiftUI

@MainActor
public final class TakeOverCard {
    public static let shared = TakeOverCard()

    private var panel: NSPanel?

    public func ask(_ goal: String, answer: @escaping (Bool) -> Void) {
        show(CardView(title: "Want me to do it?", detail: goal, answer: answer), clickable: true)
    }

    public func driving(_ goal: String) {
        show(CardView(title: "Friday is driving. Esc stops me.", detail: goal, answer: nil), clickable: false)
    }

    public func hide() {
        panel?.orderOut(nil)
    }

    private func show(_ view: CardView, clickable: Bool) {
        let panel = panel ?? {
            let made = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            made.isOpaque = false
            made.backgroundColor = .clear
            made.hasShadow = true
            made.hidesOnDeactivate = false
            made.level = .statusBar
            made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            self.panel = made
            return made
        }()
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        panel.contentView = host
        panel.ignoresMouseEvents = !clickable
        let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        panel.setFrame(CGRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 56, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
    }
}

private struct CardView: View {
    let title: String
    let detail: String
    let answer: ((Bool) -> Void)?
    private let eye = EyeColor.current

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                FridayFacePreview(avatar: EyeAvatar(rawValue: UserDefaults.standard.string(forKey: FaceSettings.avatarKey) ?? "") ?? .classic, color: eye)
                    .frame(width: 34, height: 22)
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
            }
            Text(detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            if let answer {
                HStack(spacing: 8) {
                    Button("Let Friday drive") { answer(true) }
                        .buttonStyle(.plain).padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Capsule().fill(eye.color)).foregroundStyle(.black)
                    Button("I’ll do it") { answer(false) }
                        .buttonStyle(.plain).padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Capsule().fill(Color.white.opacity(0.14))).foregroundStyle(.white)
                }
                .font(.system(size: 13, weight: .medium))
            }
        }
        .padding(16)
        .frame(width: 340, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(red: 0.03, green: 0.04, blue: 0.07).opacity(0.94)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(eye.color.opacity(0.35), lineWidth: 1))
        .shadow(color: eye.color.opacity(0.25), radius: 14)
    }
}
