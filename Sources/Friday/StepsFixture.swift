import AppKit

@MainActor
final class StepsFixture: NSObject {
    private struct Choice {
        let title: String
        let color: NSColor?
        let correct: Bool
    }

    private struct Step {
        let text: String
        let choices: [Choice]
        var sum: Int? = nil
    }

    private static var current: StepsFixture?
    private let window: NSPanel
    private let screen: NSScreen
    private let steps: [Step]
    private var index = 0
    private var field: NSTextField?

    static func run(secret: String) -> Never {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let menu = NSMenu()
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
        NSApplication.shared.mainMenu = menu
        let fixture = StepsFixture(secret: secret)
        current = fixture
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                fixture.show()
            }
        }
        NSApplication.shared.run()
        exit(0)
    }

    private init(secret: String) {
        let fruit = ["Banana", "Cherry", "Lemon", "Peach"].randomElement()!
        let others = ["Hammer", "Cloud", "Pencil", "Rocket", "Window", "Ladder", "Candle", "Bridge"].shuffled().prefix(5)
        let numbers = Array((10...99).shuffled().prefix(6))
        let colors: [(String, NSColor)] = [("red", .systemRed), ("blue", .systemBlue), ("green", .systemGreen), ("yellow", .systemYellow), ("purple", .systemPurple)]
        let wanted = colors.randomElement()!.0
        let a = Int.random(in: 11...49)
        let b = Int.random(in: 11...49)
        steps = [
            Step(text: "Press Start.", choices: [Choice(title: "Start", color: nil, correct: true)]),
            Step(text: "Press the button with the name of a fruit.",
                 choices: ([Choice(title: fruit, color: nil, correct: true)] + others.map { Choice(title: $0, color: nil, correct: false) }).shuffled()),
            Step(text: "Press the largest number.", choices: numbers.map { Choice(title: "\($0)", color: nil, correct: $0 == numbers.max()) }),
            Step(text: "Press the \(wanted) square.", choices: colors.map { Choice(title: "", color: $0.1, correct: $0.0 == wanted) }.shuffled()),
            Step(text: "Type the sum of \(a) and \(b) into the box, then press OK.", choices: [Choice(title: "OK", color: nil, correct: true)], sum: a + b),
            Step(text: "The secret phrase is \(secret). Press Done.", choices: [Choice(title: "Done", color: nil, correct: true)]),
        ]
        screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main!
        window = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 560, height: 380), styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = false
        window.title = "Friday steps"
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        super.init()
    }

    private func show() {
        let step = steps[index]
        let view = NSView(frame: CGRect(x: 0, y: 0, width: 560, height: 380))
        let label = NSTextField(labelWithString: step.text)
        label.font = .systemFont(ofSize: 18, weight: .medium)
        label.frame = CGRect(x: 24, y: 320, width: 512, height: 32)
        view.addSubview(label)
        var cells = Array((0..<12).shuffled())
        field = nil
        if step.sum != nil {
            let box = NSTextField(frame: CGRect(x: CGFloat.random(in: 24...300), y: CGFloat.random(in: 160...250), width: 200, height: 28))
            view.addSubview(box)
            field = box
            cells = cells.filter { $0 < 4 }
        }
        for (number, choice) in step.choices.enumerated() {
            let cell = cells[number]
            let button = NSButton(title: choice.title, target: self, action: #selector(pressed(_:)))
            button.tag = number
            let size = choice.color == nil ? CGSize(width: 110, height: 32) : CGSize(width: 64, height: 64)
            let origin = CGPoint(x: 24 + CGFloat(cell % 4) * 130 + .random(in: 0...10), y: 20 + CGFloat(cell / 4) * 95 + .random(in: 0...20))
            button.frame = CGRect(origin: origin, size: size)
            if let color = choice.color {
                button.isBordered = false
                button.wantsLayer = true
                button.layer?.backgroundColor = color.cgColor
                button.layer?.cornerRadius = 8
            } else {
                button.bezelStyle = .rounded
            }
            view.addSubview(button)
        }
        window.contentView = view
        let area = screen.visibleFrame.insetBy(dx: 40, dy: 40)
        window.setFrameOrigin(CGPoint(x: .random(in: area.minX...(area.maxX - 560)), y: .random(in: area.minY...(area.maxY - 400))))
        window.orderFrontRegardless()
        window.makeKey()
    }

    @objc private func pressed(_ sender: NSButton) {
        let step = steps[index]
        let typed = field?.stringValue.trimmingCharacters(in: .whitespaces) ?? ""
        let right = step.choices[sender.tag].correct && step.sum.map { Int(typed) == $0 } ?? true
        guard right else {
            report("miss \(index) \(sender.title.isEmpty ? "a square" : sender.title)\(step.sum != nil ? " box=\(typed)" : "")")
            return
        }
        report("step \(index)")
        index += 1
        if index == steps.count {
            report("finished")
            exit(0)
        }
        show()
    }

    private func report(_ line: String) {
        print("event \(line)")
        fflush(stdout)
    }
}

final class FixtureEvents: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""

    func add(_ chunk: String) {
        lock.lock()
        text += chunk
        lock.unlock()
    }

    var all: String {
        lock.lock()
        defer { lock.unlock() }
        return text
    }
}
