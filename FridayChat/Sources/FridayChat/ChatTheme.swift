import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

public enum ChatTheme {
    public enum Space {
        public static let xs: CGFloat = 4
        public static let sm: CGFloat = 8
        public static let md: CGFloat = 12
        public static let lg: CGFloat = 16
        public static let xl: CGFloat = 24
    }

    public enum Radius {
        public static let chip: CGFloat = 10
        public static let card: CGFloat = 14
        public static let bubble: CGFloat = 20
        public static let composer: CGFloat = 24
    }

    public static var surface: Color {
        #if canImport(UIKit)
        Color(.secondarySystemBackground)
        #else
        Color(nsColor: .controlBackgroundColor)
        #endif
    }

    public static var surfaceSubtle: Color {
        Color.primary.opacity(0.05)
    }

    public static var userBubble: Color {
        Color.primary.opacity(0.075)
    }

    public static var hairline: Color {
        Color.primary.opacity(0.1)
    }

    public static var background: Color {
        #if canImport(UIKit)
        Color(.systemBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }
}

public enum ChatHaptics {
    #if os(iOS)
    private static var lastStreamTick = Date.distantPast
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let select = UISelectionFeedbackGenerator()

    public static var enabled: Bool {
        UserDefaults.standard.object(forKey: "hapticsEnabled") as? Bool ?? true
    }

    @MainActor
    public static func send() {
        guard enabled else { return }
        light.impactOccurred(intensity: 0.7)
    }

    @MainActor
    public static func tap() {
        guard enabled else { return }
        select.selectionChanged()
    }

    @MainActor
    public static func streamTick() {
        guard enabled else { return }
        let now = Date()
        guard now.timeIntervalSince(lastStreamTick) >= 0.14 else { return }
        lastStreamTick = now
        soft.impactOccurred(intensity: 0.35)
    }
    #else
    public static var enabled: Bool { false }
    @MainActor public static func send() {}
    @MainActor public static func tap() {}
    @MainActor public static func streamTick() {}
    #endif
}

public func copyToClipboard(_ text: String) {
    #if canImport(UIKit)
    UIPasteboard.general.string = text
    #else
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #endif
}

func decodeChatImage(_ base64: String) -> Image? {
    guard let data = Data(base64Encoded: base64) else { return nil }
    #if canImport(UIKit)
    return UIImage(data: data).map(Image.init(uiImage:))
    #else
    return NSImage(data: data).map(Image.init(nsImage:))
    #endif
}

#if canImport(UIKit)
func decodeUIImage(_ base64: String) -> UIImage? {
    Data(base64Encoded: base64).flatMap(UIImage.init(data:))
}
#endif

func formatFileSize(_ bytes: Int) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    return formatter.string(fromByteCount: Int64(bytes))
}
