import AppKit
import Carbon

@MainActor enum TalkKey {
    private static var monitors: [Any] = []
    enum Route: Equatable {
        case voice, conversation, field(AXUIElement), editor
        func same(_ other: Route) -> Bool {
            if case .field = self, case .field = other { return true }
            return self == other
        }
    }
    enum Action: Equatable { case press, release(Bool), cancel, toggle, edit(AXUIElement), record, submit, send, discard }

    struct Gesture {
        var down: (route: Route, time: Double)?
        var first: (route: Route, deadline: Double)?
        static let doubleTapGap = 0.45
        var second = false, chord = false, started = false
        var deadline: Double? {
            if let down, !started, !chord { return down.time + 0.4 }
            return first?.deadline
        }
        mutating func tick(_ time: Double) -> [Action] {
            guard let deadline, time >= deadline else { return [] }
            if let down, !chord, !started {
                started = true
                return [down.route == .editor ? .record : .press]
            }
            if first != nil { self.first = nil; return [.toggle] }
            return []
        }
        mutating func press(_ route: Route, _ time: Double) -> [Action] {
            let actions = tick(time)
            second = first?.route.same(route) ?? false
            first = nil
            down = (route, time); started = false; chord = false
            return actions
        }
        mutating func shortcut() -> [Action] {
            first = nil
            guard let down, !chord else { return [] }
            chord = true
            return started ? [down.route == .editor ? .discard : .cancel] : []
        }
        mutating func release(_ time: Double) -> [Action] {
            guard let down else { return [] }
            let actions = tick(time)
            self.down = nil
            guard !chord else { return [] }
            if started { return actions + [down.route == .editor ? .submit : .release(true)] }
            switch down.route {
            case .conversation: return [.press, .release(false)]
            case .editor: return [.send]
            case .voice, .field:
                if second, case .field(let field) = down.route { return [.edit(field)] }
                if !second { first = (down.route, time + Self.doubleTapGap) }
                return []
            }
        }
    }

    struct ControlDoubleTap {
        private var down = false
        private var clean = false
        private var downAt: Double = 0
        private var lastTap: Double?
        static let maxPressDuration: Double = 0.35
        static let maxGap: Double = 0.45

        mutating func flagsChanged(control: Bool, otherModifiers: Bool, time: Double) -> Bool {
            if otherModifiers {
                clean = false
                lastTap = nil
                down = control
                return false
            }
            if control && !down {
                down = true
                downAt = time
                clean = true
                return false
            }
            if !control && down {
                down = false
                let wasClean = clean && (time - downAt) <= Self.maxPressDuration
                clean = false
                guard wasClean else { lastTap = nil; return false }
                if let prev = lastTap, time - prev <= Self.maxGap {
                    lastTap = nil
                    return true
                }
                lastTap = time
                return false
            }
            return false
        }

        mutating func otherKey() {
            clean = false
            lastTap = nil
        }
    }

    static func install(ready: @escaping () -> Bool, active: @escaping () -> Bool, stop: @escaping () -> Void, pressed: @escaping () -> Void, released: @escaping (Bool) -> Void, cancelled: @escaping () -> Void, toggled: @escaping () -> Void, doubleTapControl: @escaping () -> Void) {
        let writer = Writer.shared
        var gesture = Gesture()
        var controlDoubleTap = ControlDoubleTap()
        var timer: DispatchWorkItem?
        func perform(_ actions: [Action]) {
            guard Onboarding.shared.allows(actions) else { return }
            for action in actions {
                switch action {
                case .press:
                    pressed()
                case .release(let held):
                    if !held { Onboarding.shared.noteGesture("stop") }
                    released(held)
                case .cancel: cancelled()
                case .toggle: toggled()
                case .edit(let field): writer.edit(field)
                case .record: writer.overlay.dictateDown()
                case .submit: writer.overlay.dictateUp()
                case .send: writer.overlay.send()
                case .discard: writer.overlay.dictateCancel()
                }
            }
        }
        let handle: (NSEvent) -> Void = { event in
            if event.type == .flagsChanged {
                if [UInt16(kVK_Option), UInt16(kVK_RightOption), UInt16(kVK_Control), UInt16(kVK_RightControl)].contains(event.keyCode) {
                    Onboarding.shared.optionKey(event)
                }
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                let ctrl = flags.contains(.control)
                let others = !flags.intersection([.option, .command, .shift, .function]).isEmpty
                if controlDoubleTap.flagsChanged(control: ctrl, otherModifiers: others, time: event.timestamp) {
                    doubleTapControl()
                }
            } else if event.type == .keyDown {
                controlDoubleTap.otherKey()
            }
            if event.type != .flagsChanged || event.keyCode != UInt16(kVK_RightOption) {
                guard gesture.down != nil || gesture.first != nil else { return }
                let actions = gesture.shortcut()
                Log.write("talk key: other key \(event.keyCode) t=\(event.timestamp) -> \(actions)")
                perform(actions)
                if event.type == .keyDown, event.keyCode == UInt16(kVK_Escape), gesture.down != nil { stop() }
            } else if event.modifierFlags.rawValue & UInt(NX_DEVICERALTKEYMASK) != 0 {
                guard gesture.down == nil, ready() else { Log.write("talk key: down ignored t=\(event.timestamp)"); return }
                let route: Route = writer.overlay.editing ? .editor : active() ? .conversation : writer.editTarget().map(Route.field) ?? .voice
                let actions = gesture.press(route, event.timestamp)
                Log.write("talk key: down t=\(event.timestamp) route=\(route) second=\(gesture.second) -> \(actions)")
                perform(actions)
                if !event.modifierFlags.intersection([.shift, .control, .command, .function]).isEmpty { perform(gesture.shortcut()) }
            } else {
                let actions = gesture.release(event.timestamp)
                Log.write("talk key: up t=\(event.timestamp) -> \(actions)")
                perform(actions)
            }
            timer?.cancel()
            if let deadline = gesture.deadline {
                let work = DispatchWorkItem {
                    let actions = gesture.tick(deadline)
                    Log.write("talk key: wait ended deadline=\(deadline) -> \(actions)")
                    perform(actions)
                }
                timer = work
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline - event.timestamp), execute: work)
            }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: handle) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: { handle($0); return $0 }) { monitors.append(local) }
    }
}
