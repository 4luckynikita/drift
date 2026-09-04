import CoreGraphics

public struct RenderPlan: Equatable, Sendable {
    public var sourceRect: CGRect
    public var destinationRect: CGRect

    public init(sourceRect: CGRect, destinationRect: CGRect) {
        self.sourceRect = sourceRect
        self.destinationRect = destinationRect
    }
}

public enum AspectGeometry {
    public static func plan(
        sourceSize: CGSize,
        viewportSize: CGSize,
        mode: WallpaperScaleMode,
        focalPoint: NormalizedPoint
    ) -> RenderPlan {
        guard sourceSize.width > 0, sourceSize.height > 0,
            viewportSize.width > 0, viewportSize.height > 0
        else {
            return RenderPlan(sourceRect: .zero, destinationRect: .zero)
        }

        switch mode {
        case .fit:
            let scale = min(viewportSize.width / sourceSize.width, viewportSize.height / sourceSize.height)
            let fitted = CGSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
            let destination = CGRect(
                x: (viewportSize.width - fitted.width) / 2,
                y: (viewportSize.height - fitted.height) / 2,
                width: fitted.width,
                height: fitted.height
            )
            return RenderPlan(sourceRect: CGRect(origin: .zero, size: sourceSize), destinationRect: destination)

        case .fill:
            let scale = max(viewportSize.width / sourceSize.width, viewportSize.height / sourceSize.height)
            let visible = CGSize(width: viewportSize.width / scale, height: viewportSize.height / scale)
            let travelX = max(0, sourceSize.width - visible.width)
            let travelY = max(0, sourceSize.height - visible.height)
            let source = CGRect(
                x: travelX * focalPoint.x,
                y: travelY * (1 - focalPoint.y),
                width: visible.width,
                height: visible.height
            )
            return RenderPlan(sourceRect: source, destinationRect: CGRect(origin: .zero, size: viewportSize))
        }
    }
}
