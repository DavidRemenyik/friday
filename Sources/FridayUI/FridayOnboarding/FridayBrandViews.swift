import AppKit
import FridayChat
import SwiftUI

public struct FridayBrandMark: View {
    public var color: Color
    public var size: CGFloat
    public var blinking: Bool
    public var asCursor: Bool
    public var glowing: Bool

    public init(
        color: Color = EyeColor.sky.color,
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
                if glowing {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [color.opacity(0.32), color.opacity(0.08), Color.clear],
                                center: .center,
                                startRadius: size * 0.08,
                                endRadius: size * 0.72
                            )
                        )
                        .frame(width: size * 1.28, height: size * 1.28)
                        .allowsHitTesting(false)
                }

                RoundedRectangle(cornerRadius: size * 0.34, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.09, green: 0.10, blue: 0.13),
                                Color(red: 0.03, green: 0.035, blue: 0.048)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.34, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.30), color.opacity(0.45)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: max(0.8, size * 0.035)
                            )
                    )
                    .frame(width: size, height: size * 0.78)

                FridayFace(
                    inputs: FaceInputs(phase: .idle, awake: true, startAwake: true),
                    isLight: false,
                    reduceMotion: !blinking,
                    animated: blinking,
                    avatarOverride: FaceSettings.current().avatar,
                    colorOverride: .white,
                    tintOverride: color,
                    inkOverride: Color.black,
                    moodOverride: .happy
                )
                .frame(width: size * 0.84, height: size * 0.56)
            }
        }
        .frame(width: size, height: size)
        .shadow(color: glowing ? color.opacity(0.48) : .clear, radius: glowing ? max(6, size * 0.28) : 0, x: 0, y: 0)
        .shadow(color: glowing ? color.opacity(0.22) : .clear, radius: glowing ? max(14, size * 0.55) : 0, x: 0, y: 0)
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
            Circle()
                .fill(
                    RadialGradient(
                        colors: [accent.opacity(0.26), Color(red: 0.05, green: 0.055, blue: 0.075)],
                        center: .center,
                        startRadius: 2,
                        endRadius: size * 0.6
                    )
                )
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
                AgentFaceView(
                    look: AgentEyeLook.derive(from: "onboarding-agent-\(index)"),
                    inputs: FaceInputs(phase: .idle, awake: true, startAwake: true),
                    isLight: false,
                    reduceMotion: false,
                    animated: false
                )
                .frame(width: size * 0.72, height: size * 0.50)
            }
        }
        .frame(width: size, height: size)
        .overlay(
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.28), accent.opacity(0.55)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.2
                )
        )
        .shadow(color: accent.opacity(0.28), radius: 8, y: 2)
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
