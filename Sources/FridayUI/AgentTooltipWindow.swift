import AppKit
import SwiftUI

@MainActor
private final class AgentTooltipModel: ObservableObject {
    @Published var text: String = ""
}

@MainActor
final class AgentTooltipWindow {
    private let panel: NSPanel
    private let model: AgentTooltipModel

    init() {
        let model = AgentTooltipModel()
        self.model = model
        self.panel = makeAgentOverlayPanel(
            frame: CGRect(x: 0, y: 0, width: 220, height: 26),
            levelOffset: 4,
            ignoresMouseEvents: true
        ) { _ in
            AgentTooltipView(model: model)
        }
    }

    func show(text: String, below podFrame: CGRect, in screenFrame: CGRect) {
        model.text = text
        let estWidth = min(340, max(96, CGFloat(text.count) * 6.8 + 24))
        let height: CGFloat = 26
        let rawX = podFrame.midX - estWidth * 0.5
        let clampedX = min(max(rawX, screenFrame.minX + 8), screenFrame.maxX - estWidth - 8)
        let y = round(podFrame.minY - height - 5)
        panel.setFrame(CGRect(x: round(clampedX), y: y, width: ceil(estWidth), height: height), display: true)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
    }
}

private struct AgentTooltipView: View {
    @ObservedObject var model: AgentTooltipModel

    var body: some View {
        DropTooltipBadge(text: model.text)
            .lineLimit(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
}
