import Foundation

/// An axis-aligned box with a top-left origin (the way video frames and
/// SwiftUI lay out pixels). Used in pixels while tracking and in 0...1
/// fractions of the frame once stored, so overlays work at any view size.
public struct BoxRect: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        self.init(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    public init(centerX: Double, centerY: Double, width: Double, height: Double) {
        self.init(x: centerX - width / 2, y: centerY - height / 2, width: width, height: height)
    }

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var centerX: Double { x + width / 2 }
    public var centerY: Double { y + height / 2 }
    public var area: Double { max(width, 0) * max(height, 0) }

    public func intersectionArea(_ other: BoxRect) -> Double {
        let w = min(maxX, other.maxX) - max(minX, other.minX)
        let h = min(maxY, other.maxY) - max(minY, other.minY)
        return (w > 0 && h > 0) ? w * h : 0
    }

    /// Intersection over union, 0 (no overlap) to 1 (same box).
    public func iou(_ other: BoxRect) -> Double {
        let inter = intersectionArea(other)
        let union = area + other.area - inter
        return union > 0 ? inter / union : 0
    }

    public func contains(x px: Double, y py: Double) -> Bool {
        px >= minX && px <= maxX && py >= minY && py <= maxY
    }

    /// Multiplies x and width by `sx`, y and height by `sy` (pixels to
    /// fractions and back).
    public func scaled(x sx: Double, y sy: Double) -> BoxRect {
        BoxRect(x: x * sx, y: y * sy, width: width * sx, height: height * sy)
    }

    public func offset(dx: Double, dy: Double) -> BoxRect {
        BoxRect(x: x + dx, y: y + dy, width: width, height: height)
    }

    /// Clamped to 0...maxWidth, 0...maxHeight.
    public func clamped(width maxWidth: Double, height maxHeight: Double) -> BoxRect {
        let x0 = min(max(minX, 0), maxWidth), x1 = min(max(maxX, 0), maxWidth)
        let y0 = min(max(minY, 0), maxHeight), y1 = min(max(maxY, 0), maxHeight)
        return BoxRect(minX: x0, minY: y0, maxX: x1, maxY: y1)
    }

    /// Straight-line blend between two boxes, t = 0 gives self.
    public func interpolated(to other: BoxRect, t: Double) -> BoxRect {
        BoxRect(x: x + (other.x - x) * t, y: y + (other.y - y) * t,
                width: width + (other.width - width) * t, height: height + (other.height - height) * t)
    }
}

/// One player box from the detector, in pixels of the analysed frame.
public struct PlayerDetection: Hashable, Sendable {
    public var box: BoxRect
    /// Detector confidence, 0...1.
    public var score: Double
    /// Torso color, when the caller sampled it (for the tracker's color
    /// check); nil = unknown, never blocks a match.
    public var color: LabColor?

    public init(box: BoxRect, score: Double, color: LabColor? = nil) {
        self.box = box
        self.score = score
        self.color = color
    }
}
