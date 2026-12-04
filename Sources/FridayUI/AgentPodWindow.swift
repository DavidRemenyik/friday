import AppKit
import FridayChat
import SwiftUI

@MainActor
private final class AgentPodModel: ObservableObject {
    @Published var slot: AgentWallSlot
    @Published var isSelected: Bool
    @Published var isHovered: Bool = false

    init(slot: AgentWallSlot, isSelected: Bool) {
        self.slot = slot
        self.isSelected = isSelected
    }
}

@MainActor
func makeAgentOverlayPanel<Content: View>(
    frame: CGRect,
    levelOffset: Int,
    ignoresMouseEvents: Bool,
    rootView: (NSPanel) -> Content
) -> NSPanel {
    let panel = NSPanel(
        contentRect: frame,
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + levelOffset)
    panel.ignoresMouseEvents = ignoresMouseEvents
    panel.hidesOnDeactivate = false
    panel.isMovable = false
    panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    FridayWindows.include(panel)

    let hosting = NSHostingView(rootView: rootView(panel))
    hosting.sizingOptions = []
    hosting.autoresizingMask = [.width, .height]
    hosting.wantsLayer = true
    hosting.layer?.backgroundColor = NSColor.clear.cgColor
    panel.contentView = hosting
    return panel
}

@MainActor
final class AgentPodWindow {
    private let panel: NSPanel
    private let model: AgentPodModel

    var frame: CGRect { panel.frame }

    init(
        slot: AgentWallSlot,
        isSelected: Bool,
        onClick: @escaping () -> Void,
        onHoverChanged: @escaping (Bool) -> Void
    ) {
        let model = AgentPodModel(slot: slot, isSelected: isSelected)
        self.model = model
        self.panel = makeAgentOverlayPanel(
            frame: slot.frame,
            levelOffset: 3,
            ignoresMouseEvents: false
        ) { panel in
            AgentDockedPodView(
                model: model,
                panelFrameProvider: { [weak panel] in panel?.frame ?? .zero },
                onClick: onClick,
                onHoverChanged: onHoverChanged
            )
        }
    }

    func show() {
        panel.orderFrontRegardless()
    }

    func update(slot: AgentWallSlot, isSelected: Bool, animated: Bool) {
        model.slot = slot
        model.isSelected = isSelected
        guard panel.frame != slot.frame else { return }
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.26
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(slot.frame, display: true)
            }
        } else {
            panel.setFrame(slot.frame, display: true)
        }
    }

    func contains(screenPoint: CGPoint) -> Bool {
        panel.isVisible && panel.frame.contains(screenPoint)
    }

    func close() {
        panel.orderOut(nil)
        panel.close()
    }
}

private struct AgentDockedPodView: View {
    @ObservedObject var model: AgentPodModel
    let panelFrameProvider: () -> CGRect
    let onClick: () -> Void
    let onHoverChanged: (Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var look: AgentEyeLook { model.slot.look }
    private var item: IslandPromptItem { model.slot.item }

    private var shape: DockedDropShape {
        DockedDropShape(
            edge: .top,
            earRadius: AgentWallLayout.podEarRadius,
            outerCornerRadius: AgentWallLayout.podCornerRadius
        )
    }

    private var glowOpacity: Double {
        if model.isSelected { return 0.24 }
        return model.isHovered ? 0.18 : 0.11
    }

    private var strokeOpacity: Double {
        if model.isSelected { return 0.85 }
        return model.isHovered ? 0.62 : 0.34
    }

    var body: some View {
        ZStack {
            shape.fill(IslandTheme.Colors.surface)

            shape.fill(
                RadialGradient(
                    colors: [
                        look.color.opacity(glowOpacity),
                        Color.clear
                    ],
                    center: .center,
                    startRadius: 2,
                    endRadius: 26
                )
            )

            DockedDropContourShape(
                edge: .top,
                earRadius: AgentWallLayout.podEarRadius,
                outerCornerRadius: AgentWallLayout.podCornerRadius
            )
            .stroke(
                look.color.opacity(strokeOpacity),
                lineWidth: model.isSelected ? 1.15 : 0.85
            )

            AgentFaceView(
                look: look,
                inputs: FaceInputs(phase: .idle, awake: true, startAwake: true),
                isLight: false,
                reduceMotion: reduceMotion,
                gaze: { local in
                    IslandPointerGaze.vector(for: local, in: panelFrameProvider())
                }
            )
            .frame(width: 28, height: 22)
            .scaleEffect(model.isHovered ? 1.08 : 1.0)
            .animation(.spring(duration: 0.25, bounce: 0.2), value: model.isHovered)
            .padding(.horizontal, AgentWallLayout.podEarRadius)

            statusBadge
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, AgentWallLayout.podEarRadius + 1.5)
                .padding(.bottom, 2.5)
        }
        .clipShape(shape)
        .contentShape(Rectangle())
        .onHover { inside in
            guard model.isHovered != inside else { return }
            model.isHovered = inside
            if inside {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            onHoverChanged(inside)
        }
        .onTapGesture {
            IslandHaptics.play(.optionSelected)
            onClick()
        }
    }

    private var statusBadge: some View {
        ZStack {
            Circle()
                .fill(item.isQuestion ? IslandTheme.Colors.accentNudge : IslandTheme.Colors.accentSuccess)
                .frame(width: 10.5, height: 10.5)
                .overlay(
                    Circle()
                        .strokeBorder(Color.black.opacity(0.92), lineWidth: 1.2)
                )

            if item.isQuestion {
                Text("?")
                    .font(.system(size: 7.2, weight: .black, design: .rounded))
                    .foregroundStyle(Color.black)
            } else {
                Image(systemName: "checkmark")
                    .font(.system(size: 6.2, weight: .black))
                    .foregroundStyle(Color.black)
            }
        }
        .allowsHitTesting(false)
    }
}
