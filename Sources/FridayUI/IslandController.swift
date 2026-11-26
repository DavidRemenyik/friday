import AppKit
import SwiftUI

@MainActor
final class IslandScreenModel: ObservableObject {
    @Published var geometry: NotchGeometry

    init(geometry: NotchGeometry) {
        self.geometry = geometry
    }
}

private final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
public final class IslandController {
    public static let shared = IslandController()

    private var panel: NSPanel?
    private var screenModel: IslandScreenModel?
    private var screenObserver: NSObjectProtocol?

    public init() {}

    public func install(state: AppState) {
        guard panel == nil else { return }

        let initialGeometry = NotchGeometry.resolve(from: NSScreen.screens, main: NSScreen.main)
        let model = IslandScreenModel(geometry: initialGeometry)
        self.screenModel = model

        let panelFrame = computePanelFrame(for: initialGeometry)
        let panel = IslandPanel(
            contentRect: panelFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 3)
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        let rootView = IslandRootView(state: state, screenModel: model)
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hostingView

        panel.orderFrontRegardless()
        self.panel = panel

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleScreenChange()
            }
        }
    }

    private func handleScreenChange() {
        guard let panel, let screenModel else { return }
        let updated = NotchGeometry.resolve(from: NSScreen.screens, main: NSScreen.main)
        screenModel.geometry = updated
        panel.setFrame(computePanelFrame(for: updated), display: true)
        panel.orderFrontRegardless()
    }

    private func computePanelFrame(for geometry: NotchGeometry) -> NSRect {
        let width = max(IslandTheme.Panel.minWidth, geometry.notchWidth + IslandTheme.Panel.horizontalBleed * 2)
        let height = IslandTheme.Panel.height
        let originX = geometry.notchCenterX - width * 0.5
        let originY = geometry.screenFrame.maxY - height
        return NSRect(x: originX, y: originY, width: width, height: height)
    }
}
