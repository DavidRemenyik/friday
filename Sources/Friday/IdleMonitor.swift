import AppKit
import CoreGraphics
import Foundation

@MainActor
final class IdleMonitor: ObservableObject {
    static let shared = IdleMonitor()

    @Published private(set) var isScreenLocked = false
    @Published private(set) var isScreenAsleep = false

    var inputIdleProvider: () -> TimeInterval = {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    private var distributedObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []

    private init() {}

    var secondsIdle: TimeInterval {
        max(0, inputIdleProvider())
    }

    var isUserAway: Bool {
        isScreenLocked || isScreenAsleep || secondsIdle >= Config.agentIdleThresholdSeconds
    }

    func start() {
        guard distributedObservers.isEmpty else { return }
        let dist = DistributedNotificationCenter.default()
        distributedObservers = [
            dist.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.isScreenLocked = true }
            },
            dist.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.isScreenLocked = false }
            },
        ]
        let ws = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.isScreenAsleep = true }
            },
            ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.isScreenAsleep = false }
            },
            ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.isScreenLocked = true }
            },
            ws.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.isScreenLocked = false }
            },
        ]
    }

    func stop() {
        let dist = DistributedNotificationCenter.default()
        for obs in distributedObservers { dist.removeObserver(obs) }
        distributedObservers.removeAll()
        let ws = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers { ws.removeObserver(obs) }
        workspaceObservers.removeAll()
    }

    func setLockedForTest(_ locked: Bool) {
        isScreenLocked = locked
    }
}
