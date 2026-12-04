import SwiftUI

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
        var path = DockedDropContourShape(
            edge: edge,
            earRadius: earRadius,
            outerCornerRadius: outerCornerRadius
        ).path(in: rect)
        path.closeSubpath()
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
        let isVertical = edge == .left || edge == .right
        let span = isVertical ? rect.height : rect.width
        let depth = isVertical ? rect.width : rect.height
        let ear = max(0, min(earRadius, depth * 0.5, span * 0.28))
        let radius = max(0, min(outerCornerRadius, depth - ear, (span - 2 * ear) * 0.5))
        let leftX = ear
        let rightX = span - ear
        let k: CGFloat = 0.55228475

        var path = Path()
        path.move(to: .zero)
        if ear > 0 {
            path.addCurve(
                to: CGPoint(x: leftX, y: ear),
                control1: CGPoint(x: ear * k, y: 0),
                control2: CGPoint(x: leftX, y: ear * (1 - k))
            )
        }
        path.addLine(to: CGPoint(x: leftX, y: depth - radius))
        if radius > 0 {
            path.addCurve(
                to: CGPoint(x: leftX + radius, y: depth),
                control1: CGPoint(x: leftX, y: depth - radius * (1 - k)),
                control2: CGPoint(x: leftX + radius * (1 - k), y: depth)
            )
        }
        path.addLine(to: CGPoint(x: rightX - radius, y: depth))
        if radius > 0 {
            path.addCurve(
                to: CGPoint(x: rightX, y: depth - radius),
                control1: CGPoint(x: rightX - radius * (1 - k), y: depth),
                control2: CGPoint(x: rightX, y: depth - radius * (1 - k))
            )
        }
        path.addLine(to: CGPoint(x: rightX, y: ear))
        if ear > 0 {
            path.addCurve(
                to: CGPoint(x: span, y: 0),
                control1: CGPoint(x: rightX, y: ear * (1 - k)),
                control2: CGPoint(x: span - ear * k, y: 0)
            )
        }

        let transform: CGAffineTransform
        switch edge {
        case .top, .notch:
            transform = CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: rect.minX, ty: rect.minY)
        case .bottom:
            transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: rect.minX, ty: rect.maxY)
        case .left:
            transform = CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: rect.minX, ty: rect.minY)
        case .right:
            transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: rect.maxX, ty: rect.minY)
        }
        return path.applying(transform)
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
