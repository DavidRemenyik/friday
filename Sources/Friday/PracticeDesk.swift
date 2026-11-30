import AppKit

final class PracticeDesk: @unchecked Sendable {
    private struct Button {
        let title: String
        var frame: CGRect
        var small = false
    }

    private let lock = NSLock()
    private let size = CGSize(width: 1440, height: 900)
    private var stage = 0
    private var buttons: [Button] = []
    private var instruction = ""
    private var typed = ""
    private var fieldFocused = false
    private var field = CGRect.zero
    private var correct = ""
    private let sum = (Int.random(in: 11...48), Int.random(in: 11...48))
    private let letter = ["B", "C", "D", "E"].randomElement()!
    let secret = ["GREEN", "SILVER", "PURPLE", "GOLDEN", "ORANGE"].randomElement()! + " " + ["MANGO", "WALRUS", "COBALT", "TULIP", "GRANITE"].randomElement()!
    private(set) var wrong = 0
    private(set) var finished = false
    private(set) var passed = 0

    init() { layout() }

    private func layout() {
        let origin = CGPoint(x: .random(in: 120...620), y: .random(in: 110...430))
        func row(_ titles: [String], width: CGFloat = 150, height: CGFloat = 46, small: Bool = false) -> [Button] {
            titles.shuffled().enumerated().map { Button(title: $0.element, frame: CGRect(x: origin.x + CGFloat($0.offset) * (width + (small ? 6 : 18)), y: origin.y + 90, width: width, height: height), small: small) }
        }
        typed = ""
        fieldFocused = false
        field = .zero
        switch stage {
        case 0:
            instruction = "Practice desk. Press Start."
            buttons = row(["Start"])
            correct = "Start"
        case 1:
            let fruit = ["Lemon", "Cherry", "Mango", "Plum"].randomElement()!
            instruction = "Press the fruit."
            buttons = row([fruit, "Hammer", "Window"])
            correct = fruit
        case 2:
            let numbers = Array(Set((0..<4).map { _ in Int.random(in: 10...99) })).map(String.init)
            instruction = "Press the largest number."
            buttons = row(numbers, width: 90)
            correct = String(numbers.compactMap { Int($0) }.max() ?? 0)
        case 3:
            instruction = "Press the tiny key marked \(letter)."
            buttons = row(["A", "B", "C", "D", "E", "F"], width: 20, height: 16, small: true)
            correct = letter
        case 4:
            instruction = "Type the sum of \(sum.0) and \(sum.1) into the box, then press OK."
            buttons = row(["OK"])
            field = CGRect(x: origin.x, y: origin.y + 160, width: 220, height: 40)
            correct = "OK"
        default:
            instruction = "The secret phrase is \(secret). Press Done."
            buttons = row(["Done"])
            correct = "Done"
        }
    }

    func capture(maxWidth: Double) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        let scale = min(2.4, maxWidth / size.width)
        let stageNow = stage, buttons = buttons, instruction = instruction, field = field, typed = typed, focused = fieldFocused, size = size
        let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        guard let pixels, let context = NSGraphicsContext(bitmapImageRep: pixels) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.translateBy(x: 0, y: size.height * scale)
        context.cgContext.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
        NSColor(white: 0.93, alpha: 1).setFill()
        CGRect(origin: .zero, size: size).fill()
        let window = (buttons.map(\.frame) + (field == .zero ? [] : [field])).reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -60, dy: -110)
        NSColor.white.setFill()
        NSBezierPath(roundedRect: window, xRadius: 14, yRadius: 14).fill()
        func write(_ text: String, at point: CGPoint, size: CGFloat, color: NSColor = .black, bold: Bool = false) {
            NSAttributedString(string: text, attributes: [.font: bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size), .foregroundColor: color]).draw(at: point)
        }
        write("Practice desk, step \(stageNow) of 5", at: CGPoint(x: window.minX + 24, y: window.minY + 18), size: 13, color: .gray)
        write(instruction, at: CGPoint(x: window.minX + 24, y: window.minY + 44), size: 20, bold: true)
        for button in buttons {
            (button.small ? NSColor(white: 0.25, alpha: 1) : NSColor.systemBlue).setFill()
            NSBezierPath(roundedRect: button.frame, xRadius: button.small ? 3 : 9, yRadius: button.small ? 3 : 9).fill()
            let font: CGFloat = button.small ? 9 : 18
            let width = (button.title as NSString).size(withAttributes: [.font: NSFont.boldSystemFont(ofSize: font)]).width
            write(button.title, at: CGPoint(x: button.frame.midX - width / 2, y: button.frame.midY - font * 0.62), size: font, color: .white, bold: true)
        }
        if field != .zero {
            NSColor.white.setFill()
            field.fill()
            (focused ? NSColor.systemBlue : NSColor.gray).setStroke()
            let outline = NSBezierPath(rect: field)
            outline.lineWidth = focused ? 3 : 1
            outline.stroke()
            write(typed, at: CGPoint(x: field.minX + 10, y: field.minY + 9), size: 18)
        }
        NSGraphicsContext.restoreGraphicsState()
        return pixels.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }

    func act(_ name: String, _ arguments: JSON) -> JSON {
        lock.lock()
        defer { lock.unlock() }
        let number = { (key: String) in (arguments[key] as? NSNumber)?.doubleValue ?? 0 }
        switch name {
        case "click", "double_click":
            let point = CGPoint(x: number("x") / 1000 * size.width, y: number("y") / 1000 * size.height)
            if field.contains(point) {
                fieldFocused = true
                return ["status": "ok", "clicked": "text box"]
            }
            guard let button = buttons.first(where: { $0.frame.insetBy(dx: -3, dy: -3).contains(point) }) else {
                return ["status": "ok", "clicked": "nothing"]
            }
            let right = button.title == correct && (stage != 4 || typed.trimmingCharacters(in: .whitespaces) == String(sum.0 + sum.1))
            if right {
                passed += 1
                if stage == 5 { finished = true } else { stage += 1; layout() }
            } else {
                wrong += 1
            }
            return ["status": "ok", "clicked": "button \(button.title)"]
        case "type":
            guard fieldFocused else { return ["status": "error", "message": "No text field has focus."] }
            typed += (arguments["text"] as? String) ?? ""
            return ["status": "ok", "typed_into": "text box, now: \(typed)"]
        case "hotkey":
            if fieldFocused, ((arguments["keys"] as? [String]) ?? []).contains(where: { ["delete", "backspace"].contains($0.lowercased()) }) { typed = String(typed.dropLast()) }
            return ["status": "ok"]
        default:
            return ["status": "ok"]
        }
    }
}
