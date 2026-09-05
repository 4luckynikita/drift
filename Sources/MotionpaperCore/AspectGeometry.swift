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
        focalPoint: NormalizedPoint,
        zoom proposedZoom: Double = 1
    ) -> RenderPlan {
        guard sourceSize.width > 0, sourceSize.height > 0,
            viewportSize.width > 0, viewportSize.height > 0
        else {
            return RenderPlan(sourceRect: .zero, destinationRect: .zero)
        }

        let zoom = repairedZoom(proposedZoom)
        let baseScale: CGFloat
        switch mode {
        case .fit:
            baseScale = min(viewportSize.width / sourceSize.width, viewportSize.height / sourceSize.height)
        case .fill:
            baseScale = max(viewportSize.width / sourceSize.width, viewportSize.height / sourceSize.height)
        }

        let scale = baseScale * zoom
        let visible = CGSize(
            width: visibleDimension(sourceSize.width, proposed: viewportSize.width / scale),
            height: visibleDimension(sourceSize.height, proposed: viewportSize.height / scale)
        )
        let travelX = max(0, sourceSize.width - visible.width)
        let travelY = max(0, sourceSize.height - visible.height)
        let source = CGRect(
            x: travelX * focalPoint.x,
            y: travelY * (1 - focalPoint.y),
            width: visible.width,
            height: visible.height
        )
        let rendered = CGSize(width: visible.width * scale, height: visible.height * scale)
        let destination: CGRect
        if mode == .fill {
            // Fill always covers the viewport by construction. Preserve the
            // caller's exact dimensions rather than introducing round-off by
            // multiplying the derived crop back by its scale.
            destination = CGRect(origin: .zero, size: viewportSize)
        } else {
            destination = CGRect(
                x: (viewportSize.width - rendered.width) / 2,
                y: (viewportSize.height - rendered.height) / 2,
                width: rendered.width,
                height: rendered.height
            )
        }
        return RenderPlan(sourceRect: source, destinationRect: destination)
    }

    private static func repairedZoom(_ value: Double) -> CGFloat {
        guard value.isFinite else { return 1 }
        return CGFloat(
            min(
                max(value, DisplayAssignment.zoomRange.lowerBound),
                DisplayAssignment.zoomRange.upperBound
            ))
    }

    private static func visibleDimension(_ source: CGFloat, proposed: CGFloat) -> CGFloat {
        if abs(source - proposed) <= max(1, source) * 1e-12 { return source }
        return min(source, proposed)
    }
}
