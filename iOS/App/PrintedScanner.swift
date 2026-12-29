import Foundation
import ImageIO
import Vision

enum ScanFailure: Error { case image, language, empty, noEnglish }

actor PrintedScanner {
    func read(_ data: Data, crop: PageCrop, turns: Int) throws -> String {
        try Task.checkCancellation()
        guard (0...3).contains(turns),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString:Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw ScanFailure.image }
        let options: [CFString:Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(2560,max(width,height))
        ]
        guard let upright = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let rect = crop.pixels(upright.width,upright.height),
              let image = upright.cropping(to: rect) else { throw ScanFailure.image }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        #if targetEnvironment(simulator)
        request.usesCPUOnly = true
        #endif
        guard try request.supportedRecognitionLanguages().contains("en-US") else { throw ScanFailure.language }
        request.recognitionLanguages = ["en-US"]
        let orientation: [CGImagePropertyOrientation] = [.up,.right,.down,.left]
        try Task.checkCancellation()
        try VNImageRequestHandler(cgImage: image, orientation: orientation[turns], options: [:]).perform([request])
        try Task.checkCancellation()
        let lines = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
        var output = ""
        var previous: CGRect?
        for line in lines {
            guard let text = line.topCandidates(1).first?.string else { continue }
            let box = line.boundingBox
            if let above = previous {
                output += above.minY - box.maxY > 1.5 * max(above.height,box.height) ? "\n\n" : "\n"
            }
            output += text
            previous = box
        }
        guard !output.isEmpty else { throw ScanFailure.empty }
        guard output.range(of: "[A-Za-z]", options: .regularExpression) != nil else { throw ScanFailure.noEnglish }
        return output
    }
}
