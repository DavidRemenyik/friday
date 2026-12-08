import AppKit
import FridayChat
import SwiftUI

struct AgentZooPillView: View {
    @ObservedObject var model: AgentZooModel
    let panelFrameProvider: () -> CGRect
    let onHoverZoo: (Bool) -> Void
    let onPointer: (CGFloat?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var edge: DropEdge {
        AgentZooLayout.normalizedEdge(model.placement.edge)
    }

    private var shape: DockedDropShape {
        DockedDropShape(edge: edge, earRadius: AgentZooLayout.earRadius, outerCornerRadius: AgentZooLayout.cornerRadius)
    }

    private var contour: DockedDropContourShape {
        DockedDropContourShape(edge: edge, earRadius: AgentZooLayout.earRadius, outerCornerRadius: AgentZooLayout.cornerRadius)
    }

    var body: some View {
        GeometryReader { geo in
            let homeSize = AgentZooLayout.pillSize(
                count: model.jobs.count,
                edge: model.placement.edge,
                expanded: model.isExpanded,
                dragging: model.isLifted
            )
            let tuck = IslandTuckRender.compute(
                tuck: model.isTuckAnimating ? model.tuckAmount : 0,
                edge: edge,
                isHardwareNotch: false,
                homeSize: homeSize,
                earRadius: AgentZooLayout.earRadius
            )
            let bodySize = model.isTuckAnimating ? tuck.dropSize : geo.size
            let slots = AgentZooLayout.slotLayout(
                count: model.jobs.count,
                edge: edge,
                expanded: model.isExpanded,
                dragging: model.isLifted,
                in: bodySize,
                pointer: model.pointer
            )
            let crowded = AgentZooLayout.magnification(count: model.jobs.count) > 0
            let slotSize = model.isExpanded ? AgentZooLayout.expandedSlot(count: model.jobs.count) : AgentZooLayout.compactSlotSize
            let faceScale = slotSize / AgentZooLayout.expandedSlotSize
            let tuckGaze = model.tuckGaze
            let align = IslandTuckRender.alignment(edge: edge, isHardwareNotch: false)

            ZStack(alignment: align) {
                ZStack {
                    if model.isLifted {
                        Capsule(style: .continuous)
                            .fill(IslandTheme.Colors.surface)
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 1.0)
                            )
                    } else {
                        shape.fill(IslandTheme.Colors.surface)
                        contour.stroke(
                            model.isExpanded ? IslandTheme.Colors.rimNeutral : IslandTheme.Colors.rimSubtle,
                            lineWidth: 0.85
                        )
                    }

                    ForEach(Array(model.jobs.enumerated()), id: \.element.id) { idx, job in
                        if idx < slots.count {
                            let look = AgentEyeLook.derive(from: job.agentKey)
                            let isHovered = model.hoveredAgentID == job.id
                            let center = slots[idx].center

                            let fillOpacity: Double = isHovered ? 0.16 : 0.06
                            let strokeOpacity: Double = isHovered ? 0.35 : 0.2
                            let slotZ: Double = isHovered ? 35 : Double(slots[idx].scale * 20)

                            ZStack {
                                if model.isExpanded {
                                    Circle()
                                        .fill(look.color.opacity(fillOpacity))
                                        .overlay(
                                            Circle()
                                                .strokeBorder(
                                                    look.color.opacity(strokeOpacity),
                                                    lineWidth: 0.85
                                                )
                                        )
                                        .overlay {
                                            if let pct = job.clampedProgress {
                                                Circle()
                                                    .inset(by: 0.9)
                                                    .trim(from: 0, to: max(0.06, CGFloat(pct)))
                                                    .stroke(
                                                        look.color.opacity(0.88),
                                                        style: StrokeStyle(lineWidth: 1.75, lineCap: .round)
                                                    )
                                                    .rotationEffect(.degrees(-90))
                                                    .animation(reduceMotion ? .easeOut(duration: 0.14) : .spring(duration: 0.3, bounce: 0.1), value: pct)
                                            }
                                        }
                                        .frame(width: slotSize - 2, height: slotSize - 2)
                                }

                                AgentFaceView(
                                    look: look,
                                    inputs: FaceInputs(phase: .acting, awake: true, startAwake: true),
                                    isLight: false,
                                    reduceMotion: reduceMotion,
                                    gaze: { local in
                                        tuckGaze ?? IslandPointerGaze.vector(for: local, in: panelFrameProvider())
                                    }
                                )
                                .frame(width: model.isExpanded ? 26 * faceScale : 22, height: model.isExpanded ? 20 * faceScale : 17)
                                .scaleEffect(x: tuck.eyeScaleX, y: tuck.eyeScaleY)
                                .offset(tuck.contentOffset)
                                .opacity(tuck.contentOpacity)
                            }
                            .frame(width: slotSize, height: slotSize)
                            .scaleEffect(slots[idx].scale * (isHovered && !crowded ? 1.08 : 1.0))
                            .position(center)
                            .zIndex(slotZ)
                        }
                    }
                }
                .frame(width: bodySize.width, height: bodySize.height)
                .clipShape(model.isLifted ? AnyShape(Capsule(style: .continuous)) : AnyShape(shape))
                .scaleEffect(x: tuck.scaleX, y: tuck.scaleY, anchor: tuck.scaleAnchor)
                .offset(x: tuck.offset.width, y: tuck.offset.height)
                .animation(model.isTuckAnimating ? nil : (reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring), value: model.isExpanded)
                .animation(model.isTuckAnimating ? nil : (reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring), value: model.jobs.map(\.id))
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: align)
            .clipped()
        }
        .contentShape(Rectangle())
        .onHover { inside in
            onHoverZoo(inside)
        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): onPointer(AgentZooLayout.isVertical(edge) && !model.isLifted ? point.y : point.x)
            case .ended: onPointer(nil)
            }
        }
    }
}
