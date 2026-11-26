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
        DockedDropShape(edge: .top, earRadius: topCornerRadius, outerCornerRadius: bottomCornerRadius)
            .path(in: rect)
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
        DockedDropContourShape(edge: .top, earRadius: topCornerRadius, outerCornerRadius: bottomCornerRadius)
            .path(in: rect)
    }
}

struct DockedDropShape: Shape {
    var edge: DropEdge
    var earRadius: CGFloat
    var outerCornerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(earRadius, outerCornerRadius) }
        set {
            earRadius = newValue.first
            outerCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let k: CGFloat = 0.55228475
        var path = Path()

        switch edge {
        case .top, .notch:
            let ear = max(0, min(earRadius, rect.height * 0.5, rect.width * 0.28))
            let botR = max(0, min(outerCornerRadius, rect.height - ear, (rect.width - 2 * ear) * 0.5))
            let leftX = rect.minX + ear
            let rightX = rect.maxX - ear
            let topY = rect.minY
            let botY = rect.maxY

            path.move(to: CGPoint(x: rect.minX, y: topY))
            path.addLine(to: CGPoint(x: rect.maxX, y: topY))
            if ear > 0 {
                path.addCurve(
                    to: CGPoint(x: rightX, y: topY + ear),
                    control1: CGPoint(x: rect.maxX - ear * k, y: topY),
                    control2: CGPoint(x: rightX, y: topY + ear * (1 - k))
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
            path.addLine(to: CGPoint(x: leftX, y: topY + ear))
            if ear > 0 {
                path.addCurve(
                    to: CGPoint(x: rect.minX, y: topY),
                    control1: CGPoint(x: leftX, y: topY + ear * (1 - k)),
                    control2: CGPoint(x: rect.minX + ear * k, y: topY)
                )
            }
            path.closeSubpath()

        case .bottom:
            let ear = max(0, min(earRadius, rect.height * 0.5, rect.width * 0.28))
            let topR = max(0, min(outerCornerRadius, rect.height - ear, (rect.width - 2 * ear) * 0.5))
            let leftX = rect.minX + ear
            let rightX = rect.maxX - ear
            let topY = rect.minY
            let botY = rect.maxY

            path.move(to: CGPoint(x: rect.minX, y: botY))
            if ear > 0 {
                path.addCurve(
                    to: CGPoint(x: leftX, y: botY - ear),
                    control1: CGPoint(x: rect.minX + ear * k, y: botY),
                    control2: CGPoint(x: leftX, y: botY - ear * (1 - k))
                )
            }
            path.addLine(to: CGPoint(x: leftX, y: topY + topR))
            if topR > 0 {
                path.addCurve(
                    to: CGPoint(x: leftX + topR, y: topY),
                    control1: CGPoint(x: leftX, y: topY + topR * (1 - k)),
                    control2: CGPoint(x: leftX + topR * (1 - k), y: topY)
                )
            }
            path.addLine(to: CGPoint(x: rightX - topR, y: topY))
            if topR > 0 {
                path.addCurve(
                    to: CGPoint(x: rightX, y: topY + topR),
                    control1: CGPoint(x: rightX - topR * (1 - k), y: topY),
                    control2: CGPoint(x: rightX, y: topY + topR * (1 - k))
                )
            }
            path.addLine(to: CGPoint(x: rightX, y: botY - ear))
            if ear > 0 {
                path.addCurve(
                    to: CGPoint(x: rect.maxX, y: botY),
                    control1: CGPoint(x: rightX, y: botY - ear * (1 - k)),
                    control2: CGPoint(x: rect.maxX - ear * k, y: botY)
                )
            }
            path.addLine(to: CGPoint(x: rect.minX, y: botY))
            path.closeSubpath()

        case .right:
            let ear = max(0, min(earRadius, rect.width * 0.5, rect.height * 0.28))
            let outR = max(0, min(outerCornerRadius, rect.width - ear, (rect.height - 2 * ear) * 0.5))
            let leftX = rect.minX
            let rightX = rect.maxX
            let topY = rect.minY + ear
            let botY = rect.maxY - ear

            path.move(to: CGPoint(x: rightX, y: rect.minY))
            path.addLine(to: CGPoint(x: rightX, y: rect.maxY))
            if ear > 0 {
                path.addCurve(
                    to: CGPoint(x: rightX - ear, y: botY),
                    control1: CGPoint(x: rightX, y: rect.maxY - ear * k),
                    control2: CGPoint(x: rightX - ear * (1 - k), y: botY)
                )
            }
            path.addLine(to: CGPoint(x: leftX + outR, y: botY))
            if outR > 0 {
                path.addCurve(
                    to: CGPoint(x: leftX, y: botY - outR),
                    control1: CGPoint(x: leftX + outR * (1 - k), y: botY),
                    control2: CGPoint(x: leftX, y: botY - outR * (1 - k))
                )
            }
            path.addLine(to: CGPoint(x: leftX, y: topY + outR))
            if outR > 0 {
                path.addCurve(
                    to: CGPoint(x: leftX + outR, y: topY),
                    control1: CGPoint(x: leftX, y: topY + outR * (1 - k)),
                    control2: CGPoint(x: leftX + outR * (1 - k), y: topY)
                )
            }
            path.addLine(to: CGPoint(x: rightX - ear, y: topY))
            if ear > 0 {
                path.addCurve(
                    to: CGPoint(x: rightX, y: rect.minY),
                    control1: CGPoint(x: rightX - ear * (1 - k), y: topY),
                    control2: CGPoint(x: rightX, y: rect.minY + ear * k)
                )
            }
            path.closeSubpath()

        case .left:
            let ear = max(0, min(earRadius, rect.width * 0.5, rect.height * 0.28))
            let outR = max(0, min(outerCornerRadius, rect.width - ear, (rect.height - 2 * ear) * 0.5))
            let leftX = rect.minX
            let rightX = rect.maxX
            let topY = rect.minY + ear
            let botY = rect.maxY - ear

            path.move(to: CGPoint(x: leftX, y: rect.minY))
            if ear > 0 {
                path.addCurve(
                    to: CGPoint(x: leftX + ear, y: topY),
                    control1: CGPoint(x: leftX, y: rect.minY + ear * k),
                    control2: CGPoint(x: leftX + ear * (1 - k), y: topY)
                )
            }
            path.addLine(to: CGPoint(x: rightX - outR, y: topY))
            if outR > 0 {
                path.addCurve(
                    to: CGPoint(x: rightX, y: topY + outR),
                    control1: CGPoint(x: rightX - outR * (1 - k), y: topY),
                    control2: CGPoint(x: rightX, y: topY + outR * (1 - k))
                )
            }
            path.addLine(to: CGPoint(x: rightX, y: botY - outR))
            if outR > 0 {
                path.addCurve(
                    to: CGPoint(x: rightX - outR, y: botY),
                    control1: CGPoint(x: rightX, y: botY - outR * (1 - k)),
                    control2: CGPoint(x: rightX - outR * (1 - k), y: botY)
                )
            }
            path.addLine(to: CGPoint(x: leftX + ear, y: botY))
            if ear > 0 {
                path.addCurve(
                    to: CGPoint(x: leftX, y: rect.maxY),
                    control1: CGPoint(x: leftX + ear * (1 - k), y: botY),
                    control2: CGPoint(x: leftX, y: rect.maxY - ear * k)
                )
            }
            path.addLine(to: CGPoint(x: leftX, y: rect.minY))
            path.closeSubpath()
        }

        return path
    }
}

struct DockedDropContourShape: Shape {
    var edge: DropEdge
    var earRadius: CGFloat
    var outerCornerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(earRadius, outerCornerRadius) }
        set {
            earRadius = newValue.first
            outerCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let k: CGFloat = 0.55228475
        var path = Path()

        switch edge {
        case .top, .notch:
            let ear = max(0, min(earRadius, rect.height * 0.5, rect.width * 0.28))
            let botR = max(0, min(outerCornerRadius, rect.height - ear, (rect.width - 2 * ear) * 0.5))
            let leftX = rect.minX + ear
            let rightX = rect.maxX - ear
            let topY = rect.minY
            let botY = rect.maxY

            path.move(to: CGPoint(x: rect.minX, y: topY))
            if ear > 0 {
                path.addCurve(
                    to: CGPoint(x: leftX, y: topY + ear),
                    control1: CGPoint(x: rect.minX + ear * k, y: topY),
                    control2: CGPoint(x: leftX, y: topY + ear * (1 - k))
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
            path.addLine(to: CGPoint(x: rightX, y: topY + ear))
            if ear > 0 {
                path.addCurve(
                    to: CGPoint(x: rect.maxX, y: topY),
                    control1: CGPoint(x: rightX, y: topY + ear * (1 - k)),
                    control2: CGPoint(x: rect.maxX - ear * k, y: topY)
                )
            }

        case .bottom:
            let ear = max(0, min(earRadius, rect.height * 0.5, rect.width * 0.28))
            let topR = max(0, min(outerCornerRadius, rect.height - ear, (rect.width - 2 * ear) * 0.5))
            let leftX = rect.minX + ear
            let rightX = rect.maxX - ear
            let topY = rect.minY
            let botY = rect.maxY

            path.move(to: CGPoint(x: rect.minX, y: botY))
            if ear > 0 {
                path.addCurve(
                    to: CGPoint(x: leftX, y: botY - ear),
                    control1: CGPoint(x: rect.minX + ear * k, y: botY),
                    control2: CGPoint(x: leftX, y: botY - ear * (1 - k))
                )
            }
            path.addLine(to: CGPoint(x: leftX, y: topY + topR))
            if topR > 0 {
                path.addCurve(
                    to: CGPoint(x: leftX + topR, y: topY),
                    control1: CGPoint(x: leftX, y: topY + topR * (1 - k)),
                    control2: CGPoint(x: leftX + topR * (1 - k), y: topY)
                )
            }
            path.addLine(to: CGPoint(x: rightX - topR, y: topY))
            if topR > 0 {
                path.addCurve(
                    to: CGPoint(x: rightX, y: topY + topR),
                    control1: CGPoint(x: rightX - topR * (1 - k), y: topY),
                    control2: CGPoint(x: rightX, y: topY + topR * (1 - k))
                )
            }
            path.addLine(to: CGPoint(x: rightX, y: botY - ear))
            if ear > 0 {
                path.addCurve(
                    to: CGPoint(x: rect.maxX, y: botY),
                    control1: CGPoint(x: rightX, y: botY - ear * (1 - k)),
                    control2: CGPoint(x: rect.maxX - ear * k, y: botY)
                )
            }

        case .right:
            let ear = max(0, min(earRadius, rect.width * 0.5, rect.height * 0.28))
            let outR = max(0, min(outerCornerRadius, rect.width - ear, (rect.height - 2 * ear) * 0.5))
            let leftX = rect.minX
            let rightX = rect.maxX
            let topY = rect.minY + ear
            let botY = rect.maxY - ear

            path.move(to: CGPoint(x: rightX, y: rect.minY))
            if ear > 0 {
                path.addCurve(
                    to: CGPoint(x: rightX - ear, y: topY),
                    control1: CGPoint(x: rightX, y: rect.minY + ear * k),
                    control2: CGPoint(x: rightX - ear * (1 - k), y: topY)
                )
            }
            path.addLine(to: CGPoint(x: leftX + outR, y: topY))
            if outR > 0 {
                path.addCurve(
                    to: CGPoint(x: leftX, y: topY + outR),
                    control1: CGPoint(x: leftX + outR * (1 - k), y: topY),
                    control2: CGPoint(x: leftX, y: topY + outR * (1 - k))
                )
            }
            path.addLine(to: CGPoint(x: leftX, y: botY - outR))
            if outR > 0 {
                path.addCurve(
                    to: CGPoint(x: leftX + outR, y: botY),
                    control1: CGPoint(x: leftX, y: botY - outR * (1 - k)),
                    control2: CGPoint(x: leftX + outR * (1 - k), y: botY)
                )
            }
            path.addLine(to: CGPoint(x: rightX - ear, y: botY))
            if ear > 0 {
                path.addCurve(
                    to: CGPoint(x: rightX, y: rect.maxY),
                    control1: CGPoint(x: rightX - ear * (1 - k), y: botY),
                    control2: CGPoint(x: rightX, y: rect.maxY - ear * k)
                )
            }

        case .left:
            let ear = max(0, min(earRadius, rect.width * 0.5, rect.height * 0.28))
            let outR = max(0, min(outerCornerRadius, rect.width - ear, (rect.height - 2 * ear) * 0.5))
            let leftX = rect.minX
            let rightX = rect.maxX
            let topY = rect.minY + ear
            let botY = rect.maxY - ear

            path.move(to: CGPoint(x: leftX, y: rect.minY))
            if ear > 0 {
                path.addCurve(
                    to: CGPoint(x: leftX + ear, y: topY),
                    control1: CGPoint(x: leftX, y: rect.minY + ear * k),
                    control2: CGPoint(x: leftX + ear * (1 - k), y: topY)
                )
            }
            path.addLine(to: CGPoint(x: rightX - outR, y: topY))
            if outR > 0 {
                path.addCurve(
                    to: CGPoint(x: rightX, y: topY + outR),
                    control1: CGPoint(x: rightX - outR * (1 - k), y: topY),
                    control2: CGPoint(x: rightX, y: topY + outR * (1 - k))
                )
            }
            path.addLine(to: CGPoint(x: rightX, y: botY - outR))
            if outR > 0 {
                path.addCurve(
                    to: CGPoint(x: rightX - outR, y: botY),
                    control1: CGPoint(x: rightX, y: botY - outR * (1 - k)),
                    control2: CGPoint(x: rightX - outR * (1 - k), y: botY)
                )
            }
            path.addLine(to: CGPoint(x: leftX + ear, y: botY))
            if ear > 0 {
                path.addCurve(
                    to: CGPoint(x: leftX, y: rect.maxY),
                    control1: CGPoint(x: leftX + ear * (1 - k), y: botY),
                    control2: CGPoint(x: leftX, y: rect.maxY - ear * k)
                )
            }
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
