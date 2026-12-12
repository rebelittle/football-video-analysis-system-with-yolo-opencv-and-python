import CoreImage
import CoreML
import Foundation
import Vision
import FilmRoomKit

/// Reads a jersey number from a crop of one player's torso.
protocol JerseyNumberReader: AnyObject {
    var name: String { get }
    /// `crop` has its extent at the origin. Returns nil when no number
    /// can be read, which is most frames from above.
    func read(crop: CIImage) -> (number: Int, confidence: Double)?
}

/// Apple's text recognizer, used until a jersey classifier is trained.
/// Settings: accurate level, no language correction (it would "fix"
/// digits into words). Apple's own forum notes single characters are read
/// unreliably (developer.apple.com/forums/thread/842742), which hurts
/// one-digit numbers; per-track voting and the review sheet cover that.
final class VisionJerseyReader: JerseyNumberReader {
    let name = "Vision text recognition"

    func read(crop: CIImage) -> (number: Int, confidence: Double)? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.25
        do {
            try VNImageRequestHandler(ciImage: crop, options: [:]).perform([request])
        } catch {
            return nil
        }
        var best: (number: Int, confidence: Double)?
        for observation in request.results ?? [] {
            for candidate in observation.topCandidates(3) {
                guard let n = JerseyTextParser.number(from: candidate.string) else { continue }
                let c = Double(candidate.confidence)
                if c > (best?.confidence ?? 0) { best = (n, c) }
            }
        }
        return best
    }
}

/// Our own jersey-number classifier (ML/train_jersey.py), bundled as
/// App/Models/JerseyNumber.mlpackage. Classes are "0" to "99" plus "none"
/// for crops where no number shows.
final class CoreMLJerseyReader: JerseyNumberReader {
    let name = "JerseyNumber classifier"
    private let request: VNCoreMLRequest
    var minimumConfidence = 0.3

    static func bundled() -> CoreMLJerseyReader? {
        guard let url = Bundle.main.url(forResource: "JerseyNumber", withExtension: "mlmodelc"),
              let model = try? MLModel(contentsOf: url),
              let vision = try? VNCoreMLModel(for: model) else { return nil }
        return CoreMLJerseyReader(model: vision)
    }

    init(model: VNCoreMLModel) {
        request = VNCoreMLRequest(model: model)
        request.imageCropAndScaleOption = .scaleFill
    }

    func read(crop: CIImage) -> (number: Int, confidence: Double)? {
        do {
            try VNImageRequestHandler(ciImage: crop, options: [:]).perform([request])
        } catch {
            return nil
        }
        guard let top = (request.results as? [VNClassificationObservation])?.first,
              Double(top.confidence) >= minimumConfidence,
              let n = Int(top.identifier), (0...99).contains(n) else { return nil }
        return (n, Double(top.confidence))
    }
}

/// Pixel work on one player box: torso color and the crop for reading
/// the number.
final class PlayerCropper {
    private let context = CIContext(options: [.cacheIntermediates: false])

    /// The torso: from above and behind, the number sits on the upper
    /// back and shoulders, roughly the top half of the box.
    static func torso(of box: BoxRect) -> BoxRect {
        BoxRect(x: box.x + box.width * 0.1, y: box.y + box.height * 0.08,
                width: box.width * 0.8, height: box.height * 0.5)
    }

    /// Center of the torso only, so grass and arms don't tint the color.
    static func colorPatch(of box: BoxRect) -> BoxRect {
        BoxRect(x: box.x + box.width * 0.3, y: box.y + box.height * 0.2,
                width: box.width * 0.4, height: box.height * 0.3)
    }

    /// `box` is in the frame's pixels (top-left origin). The crop is scaled
    /// up so the shorter side is at least `minSide` pixels, which helps
    /// both readers with small players.
    func crop(_ frame: CIImage, box: BoxRect, minSide: Double = 96) -> CIImage? {
        let h = Double(frame.extent.height)
        let rect = CGRect(x: box.x, y: h - box.maxY, width: box.width, height: box.height)
            .intersection(frame.extent)
        guard rect.width >= 4, rect.height >= 4 else { return nil }
        let scale = max(1, minSide / Double(min(rect.width, rect.height)))
        return frame.cropped(to: rect)
            .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    }

    /// Average color of a region, as Lab.
    func averageColor(_ frame: CIImage, box: BoxRect) -> LabColor? {
        let h = Double(frame.extent.height)
        let rect = CGRect(x: box.x, y: h - box.maxY, width: box.width, height: box.height).intersection(frame.extent)
        guard rect.width >= 1, rect.height >= 1,
              let filter = CIFilter(name: "CIAreaAverage",
                                    parameters: [kCIInputImageKey: frame, kCIInputExtentKey: CIVector(cgRect: rect)]),
              let output = filter.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(output, toBitmap: &pixel, rowBytes: 4, bounds: output.extent,
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return LabColor(red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255, blue: Double(pixel[2]) / 255)
    }
}
