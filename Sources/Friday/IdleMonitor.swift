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

    private var lockObserver: NSObjectProtocol?
    private var unlockObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var resignObserver: NSObjectProtocol?
    private var activeObserver: NSObjectProtocol?
    private var started = false

    private init() {}

    var secondsIdle: TimeInterval {
        max(0, inputIdleProvider())
    }

    var isUserAway: Bool {
        isScreenLocked || isScreenAsleep || secondsIdle >= Config.agentIdleThresholdSeconds
    }

    func start() {
        guard !started else { return }
        started = true
        let dist = DistributedNotificationCenter.default()
        lockObserver = dist.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.isScreenLocked = true }
        }
        unlockObserver = dist.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.isScreenLocked = false }
        }
        let ws = NSWorkspace.shared.notificationCenter
        sleepObserver = ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.isScreenAsleep = true }
        }
        wakeObserver = ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.isScreenAsleep = false }
        }
        resignObserver = ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.isScreenLocked = true }
        }
        activeObserver = ws.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.isScreenLocked = false }
        }
    }

    func stop() {
        guard started else { return }
        started = false
        let dist = DistributedNotificationCenter.default()
        for obs in [lockObserver, unlockObserver].compactMap({ $0 }) { dist.removeObserver(obs) }
        let ws = NSWorkspace.shared.notificationCenter
        for obs in [sleepObserver, wakeObserver, resignObserver, activeObserver].compactMap({ $0 }) { ws.removeObserver(obs) }
        lockObserver = nil
        unlockObserver = nil
        sleepObserver = nil
        wakeObserver = nil
        resignObserver = nil
        activeObserver = nil
    }

    func setLockedForTest(_ locked: Bool) {
        isScreenLocked = locked
    }
}
