import Foundation

enum FridayIntroPose {
    case heroCenter, bottomRight, bottomLeft
}

public enum FridayIntroCue: Equatable, Sendable {
    case writer(text: String)
    case draw(program: String, label: String)
    case typeAndPoint(prompt: String, targetLabel: String)
    case handOff(task: String)
}

public enum FridayIntroNarration {
    public static let lines: [(text: String, cue: FridayIntroCue?)] = [
        ("Hi! I'm Friday.", nil),
        ("I live in your notch and follow along as you work.", nil),
        ("Hold right Option and I see your screen right then, and help with whatever you're doing.", nil),
        ("You never leave the app you're in.", nil),
        ("Tap right Option in any field and I'll write the reply.",
         .writer(text: "Running ten minutes late. See you at 2:10?")),
        ("Circle something, and I'll draw right over it to explain.",
         .draw(program: "circle the most interesting thing in the front window and label it", label: "this")),
        ("I can also move around and point at things, like a friend showing you the way.",
         .typeAndPoint(prompt: "Look around my screen and point at something interesting.",
                       targetLabel: "Active Mac window")),
        ("And my favorite part: I can hand work off to an agent.", .handOff(task: "Research a topic")),
        ("Talk to me, and I get it done.", nil),
    ]

    static let cardSize = CGSize(width: 316, height: 180)
    static let cursorOffset = CGPoint(x: 10, y: 18)
}
