import AppKit
import AVFoundation
import CoreText
import SwiftUI

public enum FridayPaperPalette {
    public static let paper = Color(red: 0.043, green: 0.045, blue: 0.055)
    public static let paperElevated = Color(red: 0.078, green: 0.082, blue: 0.098)
    public static let paperCard = Color.white.opacity(0.06)
    public static let paperSubtle = Color.white.opacity(0.09)
    public static let ink = Color.white
    public static let inkSecondary = Color.white.opacity(0.64)
    public static let inkTertiary = Color.white.opacity(0.42)
    public static let border = Color.white.opacity(0.12)
    public static let borderStrong = Color.white.opacity(0.20)
    public static let darkNotch = Color(red: 0.028, green: 0.030, blue: 0.038)
    public static let darkNotchSurface = Color(red: 0.075, green: 0.078, blue: 0.095)
    public static let warmHighlight = Color(red: 0.969, green: 0.882, blue: 0.569)
    public static let successGreen = Color(red: 0.133, green: 0.773, blue: 0.369)
    public static let panelFill = Color.black.opacity(0.93)
    public static let panelBorder = Color.white.opacity(0.115)
}

@MainActor
public final class FridayAssetLoader {
    public static let shared = FridayAssetLoader()

    private let appPath: String
    private var appBundle: Bundle?
    private var imageCache: [String: NSImage] = [:]
    private var audioPlayer: AVAudioPlayer?
    private var musicPlayer: AVAudioPlayer?
    private var fontsRegistered = false

    public init() {
        if let override = ProcessInfo.processInfo.environment["FRIDAY_RESOURCES_PATH"] {
            self.appPath = override
        } else {
            self.appPath = "/Applications/Friday.app"
        }
        self.appBundle = Bundle(path: appPath)
        registerFontsIfAvailable()
    }

    public var resourcesDirectory: URL {
        let candidate = URL(fileURLWithPath: appPath)
        let contentsRes = candidate.appendingPathComponent("Contents/Resources")
        if FileManager.default.fileExists(atPath: contentsRes.path) {
            return contentsRes
        }
        return candidate
    }

    public var hasExternalBundle: Bool {
        FileManager.default.fileExists(atPath: resourcesDirectory.appendingPathComponent("en.lproj").path)
    }

    private func registerFontsIfAvailable() {
        guard !fontsRegistered else { return }
        fontsRegistered = true
        let names = [
            "FridayDraw-PatrickHand.ttf",
            "FridayDraw-Barlow-Regular.ttf",
            "FridayDraw-Barlow-Medium.ttf",
            "FridayDraw-Barlow-SemiBold.ttf",
        ]
        for name in names {
            let url = resourcesDirectory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }

    public func handFont(size: CGFloat) -> Font {
        if NSFont(name: "PatrickHand-Regular", size: size) != nil {
            return .custom("PatrickHand-Regular", size: size)
        }
        return .system(size: size, weight: .medium, design: .rounded)
    }

    public func barlowFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .default)
    }

    public func image(named name: String) -> NSImage? {
        if let cached = imageCache[name] { return cached }
        if let img = appBundle?.image(forResource: name) {
            imageCache[name] = img
            return img
        }
        let fileURL = resourcesDirectory.appendingPathComponent(name)
        if let img = NSImage(contentsOf: fileURL) {
            imageCache[name] = img
            return img
        }
        return nil
    }

    public func resourceURL(named fileName: String) -> URL? {
        let url = resourcesDirectory.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func loadLanguages() -> [FridayAppLanguage] {
        guard let url = resourceURL(named: "languages.json"),
              let data = try? Data(contentsOf: url)
        else { return FridayOnboardingCatalog.fallbackLanguages }
        struct Wrapper: Decodable { let languages: [FridayAppLanguage] }
        if let decoded = try? JSONDecoder().decode(Wrapper.self, from: data), !decoded.languages.isEmpty {
            return decoded.languages
        }
        return FridayOnboardingCatalog.fallbackLanguages
    }

    public func playSound(_ fileName: String, volume: Float = 0.65) {
        guard let url = resourceURL(named: fileName) else { return }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.volume = volume
            player.prepareToPlay()
            player.play()
            audioPlayer = player
        } catch {}
    }

    public func setTourMusicPlaying(_ playing: Bool) {
        if !playing {
            musicPlayer?.stop()
            return
        }
        if let player = musicPlayer {
            if !player.isPlaying { player.play() }
            return
        }
        guard let url = resourceURL(named: "ff.m4a") else { return }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.numberOfLoops = -1
            player.volume = 0.18
            player.prepareToPlay()
            player.play()
            musicPlayer = player
        } catch {}
    }

    public func stopAllAudio() {
        audioPlayer?.stop()
        audioPlayer = nil
        musicPlayer?.stop()
        musicPlayer = nil
    }
}

public struct FridayBrandMark: View {
    public var color: Color
    public var size: CGFloat
    public var blinking: Bool
    public var asCursor: Bool
    public var glowing: Bool

    @State private var eyeScaleY: CGFloat = 1

    public init(
        color: Color = FridayCursorColorChoice.blue.color,
        size: CGFloat = 44,
        blinking: Bool = true,
        asCursor: Bool = false,
        glowing: Bool = true
    ) {
        self.color = color
        self.size = size
        self.blinking = blinking
        self.asCursor = asCursor
        self.glowing = glowing
    }

    public var body: some View {
        ZStack {
            if asCursor {
                FridayCursorArrowShape()
                    .fill(color)
                    .overlay(FridayCursorArrowShape().stroke(Color.white, lineWidth: max(1.5, size * 0.06)))
            } else {
                Canvas { ctx, sz in
                    let strokeWidth = max(2.4, sz.width * 0.145)
                    let style = StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round)

                    var left = Path()
                    let yMid = sz.height * 0.44
                    let yTop = sz.height * (0.44 - 0.19 * eyeScaleY)
                    left.move(to: CGPoint(x: sz.width * 0.18, y: yMid))
                    left.addLine(to: CGPoint(x: sz.width * 0.33, y: yTop))
                    left.addLine(to: CGPoint(x: sz.width * 0.51, y: sz.height * 0.78))
                    left.addLine(to: CGPoint(x: sz.width * 0.70, y: sz.height * 0.78))
                    ctx.stroke(left, with: .color(color), style: style)

                    var right = Path()
                    right.move(to: CGPoint(x: sz.width * 0.57, y: yMid))
                    right.addLine(to: CGPoint(x: sz.width * 0.69, y: yTop))
                    right.addLine(to: CGPoint(x: sz.width * 0.82, y: yMid))
                    ctx.stroke(right, with: .color(color), style: style)
                }
            }
        }
        .frame(width: size, height: size)
        .shadow(color: glowing ? color.opacity(0.53) : .clear, radius: glowing ? max(8, size * 0.32) : 0, x: 0, y: 0)
        .shadow(color: glowing ? color.opacity(0.28) : .clear, radius: glowing ? max(16, size * 0.65) : 0, x: 0, y: 0)
        .task(id: blinking && !asCursor) {
            guard blinking, !asCursor else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3.6))
                if Task.isCancelled { break }
                withAnimation(.easeInOut(duration: 0.09)) { eyeScaleY = 0.15 }
                try? await Task.sleep(for: .milliseconds(110))
                if Task.isCancelled { break }
                withAnimation(.spring(duration: 0.2, bounce: 0.3)) { eyeScaleY = 1.0 }
            }
        }
    }
}

public struct FridayCursorArrowShape: Shape {
    public init() {}
    public func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + rect.width * 0.16, y: rect.minY + rect.height * 0.08))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.86, y: rect.minY + rect.height * 0.52))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.52, y: rect.minY + rect.height * 0.58))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.minY + rect.height * 0.90))
        p.closeSubpath()
        return p
    }
}

public struct FridayCharacterAvatar: View {
    public let index: Int
    public let accent: Color
    public let size: CGFloat

    public init(index: Int, accent: Color, size: CGFloat = 56) {
        self.index = index
        self.accent = accent
        self.size = size
    }

    public var body: some View {
        ZStack {
            Circle().fill(accent.opacity(0.18))
            if let sheet = FridayAssetLoader.shared.image(named: "FridayCharacters"),
               let cg = sheet.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let sliceW = cg.width / 4
                let clamped = max(0, min(3, index % 4))
                let cropRect = CGRect(x: clamped * sliceW, y: 0, width: sliceW, height: cg.height)
                if let cropped = cg.cropping(to: cropRect) {
                    Image(nsImage: NSImage(cgImage: cropped, size: NSSize(width: sliceW, height: cg.height)))
                        .resizable()
                        .scaledToFill()
                        .frame(width: size, height: size)
                        .clipShape(Circle())
                }
            } else {
                FridayBrandMark(color: accent, size: size * 0.56, blinking: false, glowing: false)
            }
        }
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(accent.opacity(0.38), lineWidth: 1.5))
    }
}

public struct FridayAssetIcon: View {
    public let assetName: String?
    public let fallbackSymbol: String
    public let tint: Color
    public let size: CGFloat

    private static let monochromeTemplateAssets: Set<String> = [
        "x-logo",
        "chatgpt-logo",
        "openai-logo",
        "github-logo",
        "notion-logo",
    ]

    public init(assetName: String?, fallbackSymbol: String, tint: Color = .white, size: CGFloat = 16) {
        self.assetName = assetName
        self.fallbackSymbol = fallbackSymbol
        self.tint = tint
        self.size = size
    }

    public var body: some View {
        if let name = assetName, let nsImg = FridayAssetLoader.shared.image(named: name) {
            if Self.monochromeTemplateAssets.contains(name) {
                Image(nsImage: nsImg)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(tint)
                    .frame(width: size, height: size)
            } else {
                Image(nsImage: nsImg)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
            }
        } else {
            Image(systemName: fallbackSymbol)
                .font(.system(size: size * 0.78, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
        }
    }
}

public struct FridayGelButtonStyle: ButtonStyle {
    public let fill: Color
    public let foreground: Color
    public let compact: Bool

    public init(fill: Color = .white, foreground: Color = .black, compact: Bool = false) {
        self.fill = fill
        self.foreground = foreground
        self.compact = compact
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, compact ? 14 : 20)
            .padding(.vertical, compact ? 7 : 9)
            .background(
                Capsule()
                    .fill(fill)
                    .overlay(
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.22), Color.clear],
                                    startPoint: .top,
                                    endPoint: .center
                                )
                            )
                    )
            )
            .shadow(color: fill.opacity(0.28), radius: configuration.isPressed ? 2 : 8, y: configuration.isPressed ? 1 : 3)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.spring(duration: 0.18, bounce: 0.2), value: configuration.isPressed)
    }
}

public struct FridaySecondaryButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.88))
            .padding(.horizontal, 16)
            .padding(.vertical, 8.5)
            .background(
                Capsule()
                    .fill(Color.white.opacity(0.07))
                    .overlay(
                        RoundedRectangle(cornerRadius: 999, style: .circular)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6)
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

public struct FridayTutorialKeyCap: View {
    public let symbol: String
    public let name: String
    public let isPressed: Bool
    public let accent: Color

    public init(symbol: String, name: String, isPressed: Bool, accent: Color) {
        self.symbol = symbol
        self.name = name
        self.isPressed = isPressed
        self.accent = accent
    }

    public var body: some View {
        HStack(spacing: 4) {
            Text(symbol)
                .font(.system(size: 12.5, weight: .semibold))
            Text(name)
                .font(.system(size: 11.5, weight: .semibold))
        }
        .foregroundStyle(isPressed ? Color.white : Color.white.opacity(0.88))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isPressed ? accent : Color.white.opacity(0.08))
                .shadow(color: isPressed ? accent.opacity(0.45) : Color.black.opacity(0.35), radius: isPressed ? 6 : 2, y: isPressed ? 0 : 1.5)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isPressed ? accent : Color.white.opacity(0.18), lineWidth: 0.8)
        )
        .scaleEffect(isPressed ? 0.94 : 1.0)
        .animation(.spring(duration: 0.16, bounce: 0.25), value: isPressed)
        .accessibilityLabel("\(name) key\(isPressed ? ", pressed" : "")")
    }
}

public struct FridayMicLevelMeter: View {
    public let levels: [Float]
    public let accent: Color

    public init(levels: [Float], accent: Color) {
        self.levels = levels
        self.accent = accent
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 5) {
            ForEach(Array(levels.enumerated()), id: \.offset) { idx, level in
                let clamped = CGFloat(min(1, max(0.08, level)))
                let active = level > 0.18
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(active ? accent : Color.white.opacity(0.16))
                    .frame(width: 5, height: 8 + clamped * 34)
                    .shadow(color: active ? accent.opacity(0.45) : .clear, radius: active ? 4 : 0)
                    .animation(.easeOut(duration: 0.08), value: level)
                    .id(idx)
            }
        }
        .frame(height: 46)
        .accessibilityLabel("Microphone level meter")
    }
}

public struct FridayTapedTag: View {
    public let text: String
    public let fill: Color

    public init(text: String, fill: Color = FridayPaperPalette.warmHighlight) {
        self.text = text
        self.fill = fill
    }

    public var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(Color(red: 0.09, green: 0.09, blue: 0.11))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(fill)
                    .shadow(color: Color.black.opacity(0.28), radius: 3, y: 1.5)
            )
            .rotationEffect(.degrees(-2.2))
    }
}

public struct FridayPenUnderline: View {
    public let color: Color
    public init(color: Color) { self.color = color }

    public var body: some View {
        GeometryReader { geo in
            Path { p in
                let w = geo.size.width
                let y = geo.size.height * 0.6
                p.move(to: CGPoint(x: 0, y: y + 1))
                p.addCurve(
                    to: CGPoint(x: w, y: y - 1),
                    control1: CGPoint(x: w * 0.32, y: y - 3),
                    control2: CGPoint(x: w * 0.68, y: y + 3)
                )
            }
            .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }
        .frame(height: 8)
    }
}

public struct FridaySpokenBubble: View {
    public let text: String
    public let accent: Color

    public init(text: String, accent: Color) {
        self.text = text
        self.accent = accent
    }

    public var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "quote.bubble.fill")
                .font(.system(size: 12))
                .foregroundStyle(accent)
            Text("“\(text)”")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.92))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(Color.white.opacity(0.07))
                .overlay(RoundedRectangle(cornerRadius: 999, style: .circular).strokeBorder(accent.opacity(0.38), lineWidth: 1))
        )
    }
}

public struct FridayDarkPanelSurface<Content: View>: View {
    public let cornerRadius: CGFloat
    public let content: Content

    public init(cornerRadius: CGFloat = 22, @ViewBuilder content: () -> Content) {
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    public var body: some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(FridayPaperPalette.panelFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.055), Color.clear],
                                    startPoint: .top,
                                    endPoint: .center
                                )
                            )
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(FridayPaperPalette.panelBorder, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.55), radius: 24, x: 0, y: 12)
    }
}
