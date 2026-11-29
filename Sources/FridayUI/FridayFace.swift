import AppKit
import FridayChat
import SwiftUI

public typealias FaceMood = FridayChat.FaceMood
public typealias EyeAvatar = FridayChat.EyeAvatar
public typealias EyeColor = FridayChat.EyeColor
public typealias FaceSettings = FridayChat.FaceSettings
public typealias FridayFacePreview = FridayChat.FridayFacePreview

extension AgentPhase {
    var facePhase: FacePhase {
        switch self {
        case .idle: return .idle
        case .connecting: return .connecting
        case .listening: return .listening
        case .thinking: return .thinking
        case .speaking: return .speaking
        case .acting: return .acting
        case .error: return .error
        }
    }
}

enum IslandPointerGaze {
    @MainActor
    static func vector(for local: CGRect) -> CGPoint {
        let panel = IslandController.shared.panelFrame
        guard panel != .zero else { return .zero }
        let center = CGPoint(x: panel.minX + local.midX, y: panel.maxY - local.midY)
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - center.x
        let dy = center.y - mouse.y
        let distance = max(1, hypot(dx, dy))
        let reach = min(1, distance / 180)
        return CGPoint(x: dx / distance * reach, y: dy / distance * reach)
    }
}
