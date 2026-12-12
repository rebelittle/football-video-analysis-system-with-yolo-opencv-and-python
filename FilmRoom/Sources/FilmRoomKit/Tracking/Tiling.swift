import Foundation

/// Splitting a frame into overlapping detector-sized tiles and merging the
/// boxes back (the SAHI idea: small players stay big enough for the model
/// to see). Pure math so it is unit tested; the app does the pixel work.
public enum Tiling {
    /// Tile rectangles (pixels) covering a `width` x `height` image with
    /// tiles of `tileWidth` x `tileHeight`, overlapping by at least
    /// `overlap` (0...0.9) of a tile. Tiles are spread evenly so the last
    /// one ends exactly on the image edge. An image smaller than a tile
    /// gets one tile (the caller scales or pads it).
    public static func tiles(width: Double, height: Double, tileWidth: Double, tileHeight: Double,
                             overlap: Double = 0.15) -> [BoxRect] {
        func starts(_ length: Double, _ tile: Double) -> [Double] {
            guard length > tile, tile > 0 else { return [0] }
            let step = tile * (1 - min(max(overlap, 0), 0.9))
            let count = Int(((length - tile) / step).rounded(.up)) + 1
            let spacing = (length - tile) / Double(count - 1)
            return (0..<count).map { Double($0) * spacing }
        }
        var result: [BoxRect] = []
        for y in starts(height, tileHeight) {
            for x in starts(width, tileWidth) {
                result.append(BoxRect(x: x, y: y, width: min(tileWidth, width), height: min(tileHeight, height)))
            }
        }
        return result
    }

    /// Greedy non-maximum suppression. Also drops a box mostly inside a
    /// higher-scoring one (`containment`), which removes the half-player
    /// boxes that appear where a tile edge cuts through someone.
    public static func suppress(_ detections: [PlayerDetection], iouThreshold: Double = 0.5,
                                containment: Double = 0.8) -> [PlayerDetection] {
        let sorted = detections.sorted { $0.score > $1.score }
        var kept: [PlayerDetection] = []
        for d in sorted {
            let clash = kept.contains { k in
                if k.box.iou(d.box) > iouThreshold { return true }
                let inter = k.box.intersectionArea(d.box)
                return d.box.area > 0 && inter / d.box.area > containment
            }
            if !clash { kept.append(d) }
        }
        return kept
    }
}
