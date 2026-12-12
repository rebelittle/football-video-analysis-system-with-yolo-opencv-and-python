import CoreImage
import CoreML
import Foundation
import Vision
import FilmRoomKit

/// Finds players in one tile of a frame. Boxes come back in the tile's
/// pixels with a top-left origin. `TiledDetector` handles cutting the frame
/// into tiles and putting the boxes back together.
protocol PlayerDetecting: AnyObject {
    /// Shown in the review sheet so results from different models can be told apart.
    var name: String { get }
    /// The tile size the model wants, in pixels.
    var tileWidth: Int { get }
    var tileHeight: Int { get }
    /// How much to shrink the frame before tiling (1 = full resolution).
    /// Fewer tiles is faster; too much shrinking loses far-away players.
    var frameScale: Double { get }
    /// `tile` has its extent at the origin and is tileWidth x tileHeight.
    func detect(tile: CIImage) throws -> [PlayerDetection]
}

/// Cuts a frame into overlapping tiles, runs the detector on each, and
/// merges the boxes (Tiling in FilmRoomKit does the math).
final class TiledDetector {
    let detector: PlayerDetecting
    var overlap = 0.15
    /// Replaces the detector's own frame scale (camera-view tuning, see
    /// TrackingProfile). Only for our trained model: Vision's detector
    /// works on whole 720p tiles and keeps its own.
    var frameScaleOverride: Double?

    init(detector: PlayerDetecting) { self.detector = detector }

    var frameScale: Double {
        if let frameScaleOverride, detector is RFDETRDetector { return frameScaleOverride }
        return detector.frameScale
    }

    /// `frame` is a whole video frame with its extent at the origin.
    /// Returns boxes in the frame's pixels, top-left origin.
    func detect(frame: CIImage) throws -> [PlayerDetection] {
        let width = frame.extent.width, height = frame.extent.height
        let scale = frameScale
        let scaled = frame.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let tiles = Tiling.tiles(width: Double(width) * scale, height: Double(height) * scale,
                                 tileWidth: Double(detector.tileWidth), tileHeight: Double(detector.tileHeight),
                                 overlap: overlap)
        var all: [PlayerDetection] = []
        let scaledHeight = Double(height) * scale
        for tile in tiles {
            // CoreImage has a bottom-left origin; tiles are top-left.
            let ciY = scaledHeight - tile.maxY
            let piece = scaled
                .cropped(to: CGRect(x: tile.x, y: ciY, width: tile.width, height: tile.height))
                .transformed(by: CGAffineTransform(translationX: -tile.x, y: -ciY))
            for d in try detector.detect(tile: piece) {
                let box = d.box.offset(dx: tile.x, dy: tile.y).scaled(x: 1 / scale, y: 1 / scale)
                all.append(PlayerDetection(box: box.clamped(width: Double(width), height: Double(height)), score: d.score))
            }
        }
        return Tiling.suppress(all)
    }
}

/// Our own trained RF-DETR model (see ML/README.md), bundled as
/// App/Models/PlayerDetector.mlpackage. RF-DETR's Core ML export takes a
/// 1x3xHxW float array normalised with ImageNet mean/std and returns 300
/// boxes (normalised cx, cy, w, h) plus one logit per class; a box's score
/// is the sigmoid of its logit. Checked against rfdetr 1.13.1's exporter
/// and post-processing code (models/postprocess.py).
final class RFDETRDetector: PlayerDetecting {
    let name = "RF-DETR PlayerDetector"
    let tileWidth: Int
    let tileHeight: Int
    let frameScale: Double
    /// Boxes under this are dropped before tracking (ByteTrack's low bar).
    var minimumScore = 0.1

    private let model: MLModel
    private let inputName: String
    private let boxesName: String
    private let logitsName: String
    /// Which logits are "player". nil = the best of all classes, right for
    /// a one-class model.
    private let playerClasses: [Int]?
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var scratch: CVPixelBuffer?

    private static let mean: [Float] = [0.485, 0.456, 0.406]
    private static let std: [Float] = [0.229, 0.224, 0.225]

    /// nil when no detector model is bundled yet.
    static func bundled() -> RFDETRDetector? {
        guard let url = Bundle.main.url(forResource: "PlayerDetector", withExtension: "mlmodelc") else { return nil }
        return try? RFDETRDetector(compiledModelURL: url)
    }

    init(compiledModelURL url: URL) throws {
        let config = MLModelConfiguration()
        config.computeUnits = .all
        model = try MLModel(contentsOf: url, configuration: config)
        let description = model.modelDescription
        guard let input = description.inputDescriptionsByName.first,
              let shape = input.value.multiArrayConstraint?.shape.map(\.intValue), shape.count == 4 else {
            throw DetectorError.unexpectedModel("input is not a 1x3xHxW array")
        }
        inputName = input.key
        tileHeight = shape[2]
        tileWidth = shape[3]
        // coremltools names the outputs itself (for example "concat_2"),
        // so find them by shape: the boxes end in 4.
        var boxes: String?, logits: String?
        for (name, output) in description.outputDescriptionsByName {
            guard let last = output.multiArrayConstraint?.shape.last?.intValue else { continue }
            if last == 4, boxes == nil { boxes = name } else if logits == nil { logits = name }
        }
        guard let boxes, let logits else { throw DetectorError.unexpectedModel("missing boxes or logits output") }
        boxesName = boxes
        logitsName = logits
        let metadata = description.metadata[.creatorDefinedKey] as? [String: String] ?? [:]
        playerClasses = metadata["filmroom.player_classes"]?
            .split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        frameScale = metadata["filmroom.frame_scale"].flatMap(Double.init) ?? 0.6
    }

    func detect(tile: CIImage) throws -> [PlayerDetection] {
        let input = try makeInput(tile)
        let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: [inputName: input]))
        guard let boxes = out.featureValue(for: boxesName)?.multiArrayValue,
              let logits = out.featureValue(for: logitsName)?.multiArrayValue else { return [] }
        let queries = boxes.shape[1].intValue
        let classes = logits.shape[2].intValue
        let w = Double(tileWidth), h = Double(tileHeight)
        var result: [PlayerDetection] = []
        for q in 0..<queries {
            var best = -Double.infinity
            for c in 0..<classes where playerClasses?.contains(c) ?? true {
                best = max(best, logits[[0, q, c] as [NSNumber]].doubleValue)
            }
            let score = 1 / (1 + exp(-best))
            guard score >= minimumScore else { continue }
            let cx = boxes[[0, q, 0] as [NSNumber]].doubleValue, cy = boxes[[0, q, 1] as [NSNumber]].doubleValue
            let bw = boxes[[0, q, 2] as [NSNumber]].doubleValue, bh = boxes[[0, q, 3] as [NSNumber]].doubleValue
            result.append(PlayerDetection(box: BoxRect(centerX: cx * w, centerY: cy * h, width: bw * w, height: bh * h),
                                          score: score))
        }
        return result
    }

    /// Renders the tile to BGRA and writes the normalised planar floats.
    private func makeInput(_ tile: CIImage) throws -> MLMultiArray {
        if scratch == nil {
            let attrs: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
            CVPixelBufferCreate(kCFAllocatorDefault, tileWidth, tileHeight, kCVPixelFormatType_32BGRA,
                                attrs as CFDictionary, &scratch)
        }
        guard let buffer = scratch else { throw DetectorError.unexpectedModel("no pixel buffer") }
        context.render(tile, to: buffer, bounds: CGRect(x: 0, y: 0, width: tileWidth, height: tileHeight),
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        let array = try MLMultiArray(shape: [1, 3, NSNumber(value: tileHeight), NSNumber(value: tileWidth)],
                                     dataType: .float32)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return array }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let plane = tileWidth * tileHeight
        let out = array.dataPointer.bindMemory(to: Float.self, capacity: plane * 3)
        let m = Self.mean, s = Self.std
        for y in 0..<tileHeight {
            let row = base + y * rowBytes
            for x in 0..<tileWidth {
                let px = row + x * 4   // B, G, R, A
                let i = y * tileWidth + x
                out[i] = (Float(px[2]) / 255 - m[0]) / s[0]
                out[plane + i] = (Float(px[1]) / 255 - m[1]) / s[1]
                out[2 * plane + i] = (Float(px[0]) / 255 - m[2]) / s[2]
            }
        }
        return array
    }

    enum DetectorError: LocalizedError {
        case unexpectedModel(String)
        var errorDescription: String? {
            switch self { case .unexpectedModel(let why): "PlayerDetector model not usable: \(why)." }
        }
    }
}

/// Apple's built-in person detector. Needs no training, so tracking works
/// on day one, but it was made for people at eye level, not small players
/// seen from 40+ feet up: expect missed players and treat its boxes as a
/// starting point until our own RF-DETR model is trained.
final class VisionHumanDetector: PlayerDetecting {
    let name = "Vision human rectangles (built in, untrained)"
    let tileWidth = 1280
    let tileHeight = 720
    let frameScale = 1.0

    func detect(tile: CIImage) throws -> [PlayerDetection] {
        let request = VNDetectHumanRectanglesRequest()
        request.upperBodyOnly = false
        try VNImageRequestHandler(ciImage: tile, options: [:]).perform([request])
        let w = tile.extent.width, h = tile.extent.height
        return (request.results ?? []).map { obs in
            // Vision boxes are 0...1 with a bottom-left origin.
            let b = obs.boundingBox
            return PlayerDetection(box: BoxRect(x: b.minX * w, y: (1 - b.maxY) * h, width: b.width * w, height: b.height * h),
                                   score: Double(obs.confidence))
        }
    }
}
