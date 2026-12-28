import AVFoundation
import Foundation

// Run with xcrun swift on the Mac that recorded the simulator.
enum MovieError: Error { case unreadable }

guard #available(macOS 13, *) else { throw MovieError.unreadable }
let movie = AVURLAsset(url: URL(fileURLWithPath: CommandLine.arguments[1]))
let duration = try await movie.load(.duration)
let tracks = try await movie.loadTracks(withMediaType: .video)
guard duration.seconds.isFinite, duration.seconds > 0,
      !tracks.isEmpty else {
    throw MovieError.unreadable
}
let generator = AVAssetImageGenerator(asset: movie)
let frame = try await generator.image(at: CMTimeMultiplyByFloat64(duration, multiplier: 0.5))
guard frame.image.width > 0, frame.image.height > 0 else { throw MovieError.unreadable }
print("movie seconds=\(duration.seconds) pixels=\(frame.image.width)x\(frame.image.height)")
