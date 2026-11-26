import SwiftUI

struct NotchShape: Shape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let topR = max(0, min(topCornerRadius, rect.height * 0.5, rect.width * 0.25))
        let botR = max(0, min(bottomCornerRadius, rect.height - topR, (rect.width - 2 * topR) * 0.5))
        let leftX = rect.minX + topR
        let rightX = rect.maxX - topR
        let topY = rect.minY
        let botY = rect.maxY
        let k: CGFloat = 0.55228475

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: topY))
        path.addLine(to: CGPoint(x: rect.maxX, y: topY))

        if topR > 0 {
            path.addCurve(
                to: CGPoint(x: rightX, y: topY + topR),
                control1: CGPoint(x: rect.maxX - topR * k, y: topY),
                control2: CGPoint(x: rightX, y: topY + topR * (1 - k))
            )
        }

        path.addLine(to: CGPoint(x: rightX, y: botY - botR))

        if botR > 0 {
            path.addCurve(
                to: CGPoint(x: rightX - botR, y: botY),
                control1: CGPoint(x: rightX, y: botY - botR * (1 - k)),
                control2: CGPoint(x: rightX - botR * (1 - k), y: botY)
            )
        }

        path.addLine(to: CGPoint(x: leftX + botR, y: botY))

        if botR > 0 {
            path.addCurve(
                to: CGPoint(x: leftX, y: botY - botR),
                control1: CGPoint(x: leftX + botR * (1 - k), y: botY),
                control2: CGPoint(x: leftX, y: botY - botR * (1 - k))
            )
        }

        path.addLine(to: CGPoint(x: leftX, y: topY + topR))

        if topR > 0 {
            path.addCurve(
                to: CGPoint(x: rect.minX, y: topY),
                control1: CGPoint(x: leftX, y: topY + topR * (1 - k)),
                control2: CGPoint(x: rect.minX + topR * k, y: topY)
            )
        }

        path.closeSubpath()
        return path
    }
}

struct NotchContourShape: Shape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let topR = max(0, min(topCornerRadius, rect.height * 0.5, rect.width * 0.25))
        let botR = max(0, min(bottomCornerRadius, rect.height - topR, (rect.width - 2 * topR) * 0.5))
        let leftX = rect.minX + topR
        let rightX = rect.maxX - topR
        let topY = rect.minY
        let botY = rect.maxY
        let k: CGFloat = 0.55228475

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: topY))

        if topR > 0 {
            path.addCurve(
                to: CGPoint(x: leftX, y: topY + topR),
                control1: CGPoint(x: rect.minX + topR * k, y: topY),
                control2: CGPoint(x: leftX, y: topY + topR * (1 - k))
            )
        }

        path.addLine(to: CGPoint(x: leftX, y: botY - botR))

        if botR > 0 {
            path.addCurve(
                to: CGPoint(x: leftX + botR, y: botY),
                control1: CGPoint(x: leftX, y: botY - botR * (1 - k)),
                control2: CGPoint(x: leftX + botR * (1 - k), y: botY)
            )
        }

        path.addLine(to: CGPoint(x: rightX - botR, y: botY))

        if botR > 0 {
            path.addCurve(
                to: CGPoint(x: rightX, y: botY - botR),
                control1: CGPoint(x: rightX - botR * (1 - k), y: botY),
                control2: CGPoint(x: rightX, y: botY - botR * (1 - k))
            )
        }

        path.addLine(to: CGPoint(x: rightX, y: topY + topR))

        if topR > 0 {
            path.addCurve(
                to: CGPoint(x: rect.maxX, y: topY),
                control1: CGPoint(x: rightX, y: topY + topR * (1 - k)),
                control2: CGPoint(x: rect.maxX - topR * k, y: topY)
            )
        }

        return path
    }
}

struct IslandShakeEffect: GeometryEffect {
    var amplitude: CGFloat
    var shakes: CGFloat
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let decay = max(0, 1 - progress)
        let offset = amplitude * sin(progress * .pi * 2 * shakes) * decay * decay
        return ProjectionTransform(CGAffineTransform(translationX: offset, y: 0))
    }
}
