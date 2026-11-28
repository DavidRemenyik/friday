import AppKit
import ApplicationServices
import AVFoundation
import ScreenCaptureKit

@MainActor
final class Permissions: ObservableObject {
    static let shared = Permissions()

    enum Kind: String, CaseIterable {
        case microphone, screen, accessibility

        var title: String {
            switch self {
            case .microphone: return "Microphone"
            case .screen: return "Screen Recording"
            case .accessibility: return "Accessibility"
            }
        }

        var settings: URL {
            let pane = ["microphone": "Microphone", "screen": "ScreenCapture", "accessibility": "Accessibility"][rawValue] ?? ""
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)")!
        }
    }

    enum State: String { case granted, restart, missing }

    @Published private(set) var states: [Kind: State] = [:]
    var changed: (Kind, State) -> Void = { _, _ in }
    private var polling: Task<Void, Never>?

    subscript(kind: Kind) -> State { states[kind] ?? .missing }
    var missing: [Kind] { Kind.allCases.filter { self[$0] != .granted } }

    func refresh() async {
        let screen = await Self.screen()
        set(.microphone, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized ? .granted : .missing)
        set(.screen, screen)
        set(.accessibility, Computer.isTrusted ? .granted : .missing)
        if missing.isEmpty {
            polling?.cancel()
            polling = nil
        } else if polling == nil {
            polling = Task { [weak self] in
                while true {
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    await self?.refresh()
                }
            }
        }
    }

    func failed(_ kind: Kind) async {
        let before = self[kind]
        await refresh()
        if self[kind] == before, before != .granted { changed(kind, before) }
    }

    func request(_ kind: Kind) {
        if register(kind) { NSWorkspace.shared.open(kind.settings) }
    }

    @discardableResult func register(_ kind: Kind) -> Bool {
        switch kind {
        case .microphone:
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else { return true }
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
            return false
        case .screen: CGRequestScreenCaptureAccess()
        case .accessibility:
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        }
        return true
    }

    private func set(_ kind: Kind, _ state: State) {
        guard states[kind] != state else { return }
        states[kind] = state
        changed(kind, state)
    }

    private nonisolated static func screen() async -> State {
        guard Screen.hasPermission else { return grantedSinceLaunch ? .restart : .missing }
        let works = try? await withDeadline(seconds: 3) {
            _ = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            return true
        }
        return works == true ? .granted : .missing
    }

    // This process keeps the answer it got at launch; other apps' window titles show up as soon as the grant exists.
    private nonisolated static var grantedSinceLaunch: Bool {
        let windows = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        return windows?.contains { window in
            guard let owner = window[kCGWindowOwnerPID as String] as? Int32, owner != getpid(),
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let name = window[kCGWindowName as String] as? String else { return false }
            return !name.isEmpty
        } ?? false
    }

    static func selftest() async -> Bool {
        let permissions = Permissions()
        var seen: [Kind: State] = [:]
        permissions.changed = { seen[$0] = $1 }
        await permissions.refresh()
        permissions.polling?.cancel()
        for kind in Kind.allCases { print("\(kind.rawValue): \(permissions[kind].rawValue)") }
        let captured = (try? await Screen.capture()) != nil
        print("screen capture works: \(captured)")
        let truthful = (permissions[.screen] == .granted) == captured && seen == permissions.states

        let responses: [JSON] = [["name": "click", "response": ["status": "ok"]], ["name": "look_at_screen", "response": ["status": "ok"]]]
        let blind = Agent.withoutScreen(responses)
        let last = blind.last?["response"] as? JSON
        let told = last?["status"] as? String == "error" && last?["screen"] != nil
            && (blind.first?["response"] as? JSON)?["status"] as? String == "ok"
        let action = Agent.withoutScreen([responses[0]]).last?["response"] as? JSON
        let kept = action?["status"] as? String == "ok" && action?["screen"] != nil

        let account = Account.selftest()
        print("truthful: \(truthful), model told: \(told && kept), account file: \(account)")
        return truthful && told && kept && account
    }
}
