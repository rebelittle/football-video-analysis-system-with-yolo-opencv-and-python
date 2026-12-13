// Reads a game video sequentially (hardware decode) and OCRs the broadcast
// score bug every N frames with Apple Vision. Writes TSV: time \t text.
// Usage: scorebug_ocr VIDEO OUT.tsv [everyNFrames=15] [startSec=0] [endSec=inf]
import AVFoundation
import Vision
import CoreImage

let args = CommandLine.arguments
let url = URL(fileURLWithPath: args[1])
let outPath = args[2]
let every = args.count > 3 ? Int(args[3])! : 15
let startSec = args.count > 4 ? Double(args[4])! : 0
let endSec = args.count > 5 ? Double(args[5])! : .infinity

let asset = AVURLAsset(url: url)
let track = asset.tracks(withMediaType: .video)[0]
let reader = try! AVAssetReader(asset: asset)
if startSec > 0 || endSec.isFinite {
    let dur = endSec.isFinite ? endSec - startSec : asset.duration.seconds - startSec
    reader.timeRange = CMTimeRange(start: CMTime(seconds: startSec, preferredTimescale: 600),
                                   duration: CMTime(seconds: dur, preferredTimescale: 600))
}
let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange])
out.alwaysCopiesSampleData = false
reader.add(out)
reader.startReading()

FileManager.default.createFile(atPath: outPath, contents: nil)
let fh = FileHandle(forWritingAtPath: outPath)!
// Score bug band: top of a 1920x1080 frame (y 0..80), x 300..1650.
// Vision uses normalized coords with origin bottom-left.
let roi = CGRect(x: 300.0/1920, y: 1 - 80.0/1080, width: 1350.0/1920, height: 80.0/1080)
var i = 0
var lastPrint = Date()
while let sb = out.copyNextSampleBuffer() {
    defer { i += 1 }
    if i % every != 0 { continue }
    guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
    let t = CMSampleBufferGetPresentationTimeStamp(sb).seconds
    let req = VNRecognizeTextRequest()
    req.recognitionLevel = .accurate
    req.usesLanguageCorrection = false
    req.regionOfInterest = roi
    let h = VNImageRequestHandler(cvPixelBuffer: pb, options: [:])
    try? h.perform([req])
    let obs = (req.results ?? []).sorted { $0.boundingBox.minX < $1.boundingBox.minX }
    let parts = obs.compactMap { o -> String? in
        guard let c = o.topCandidates(1).first else { return nil }
        let b = o.boundingBox
        let x = Int((roi.minX + b.minX * roi.width) * 1920)
        return "\(x):\(c.string)"
    }
    fh.write("\(String(format: "%.2f", t))\t\(parts.joined(separator: " | "))\n".data(using: .utf8)!)
    if Date().timeIntervalSince(lastPrint) > 30 {
        print(String(format: "ocr at %.1f min", t / 60)); fflush(stdout); lastPrint = Date()
    }
}
print("OCR DONE status=\(reader.status.rawValue) err=\(String(describing: reader.error))")
