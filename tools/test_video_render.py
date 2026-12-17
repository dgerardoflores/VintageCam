"""Exercise the video compositor with a generated clip on macOS.
The color engine is replaced with an identity filter for this integration test.
"""
from pathlib import Path
import subprocess
import math
import struct
import wave
import tempfile

root = Path(__file__).resolve().parents[1]
stub = """
import CoreImage
import Foundation
struct EditRecipe: Codable, Equatable, Sendable { var crop = CropSettings() }
struct AdaptiveProfile: Sendable {
    enum Scene { case fixed }
    let scene: Scene
    let exposure: Double
    let grainScale: Double
    var warmthCorrection: Double = 0
    var medianLuma: Double = 0.5
    var meanWarmth: Double = 0
    static let fixed = Self(scene: .fixed, exposure: 0, grainScale: 1)
}
enum PhotoFilter {
    static func grade(_ image: CIImage, recipe: EditRecipe, profile: AdaptiveProfile?,
                      textureScale: CGFloat?) -> CIImage { image }
}
enum VideoAudioMode: String, Codable, Sendable { case microphone, music, both }
enum VideoAudioExporter {
    enum Failure: Error { case unavailable, export }
}
"""
runner = """
import AVFoundation
import CoreVideo
import Foundation
@main struct Runner {
    static func main() async throws {
        let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let source = dir.appendingPathComponent("source.mov")
        let writer = try AVAssetWriter(outputURL: source, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                          kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error! }
        writer.startSession(atSourceTime: .zero)
        for n in 0..<60 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(10)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, 320, 240, kCVPixelFormatType_32BGRA,
                nil, &buffer)
            guard let buffer else { fatalError("No buffer") }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                memset(base, Int32(n * 3), CVPixelBufferGetDataSize(buffer))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            precondition(adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(n), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error! }
        var edits = VideoEdits()
        edits.start = 0.25
        edits.end = 0.75
        edits.speed = 2
        edits.format = .story
        let music = dir.appendingPathComponent("tone.wav")
        edits.musicVolume = 0.4
        let output = try await VideoRender.export(source, music: music, edits: edits)
        defer { try? FileManager.default.removeItem(at: output) }
        let asset = AVURLAsset(url: output)
        let duration = try await asset.load(.duration).seconds
        let track = try await asset.loadTracks(withMediaType: .video).first!
        let size = try await track.load(.naturalSize)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        precondition(!audio.isEmpty, "Missing soundtrack")
        precondition(abs(duration - 0.5) < 0.15, "Unexpected duration: \\(duration)")
        precondition(abs(size.width / size.height - 9.0 / 16.0) < 0.03, "Unexpected size: \\(size)")
        print("Video export checks passed", duration, size)
    }
}
"""
with tempfile.TemporaryDirectory() as temp:
    folder = Path(temp)
    (folder / "Stub.swift").write_text(stub)
    (folder / "Runner.swift").write_text(runner)
    subprocess.run(["swiftc", "-parse-as-library", "-module-cache-path", str(folder / "cache"),
                    str(folder / "Stub.swift"), str(folder / "Runner.swift"),
                    str(root / "VintageCam/VintageCrop.swift"), str(root / "VintageCam/VideoProjects.swift"),
                    "-o", str(folder / "test")], check=True)
    with wave.open(str(folder / "tone.wav"), "wb") as tone:
        tone.setnchannels(1)
        tone.setsampwidth(2)
        tone.setframerate(44100)
        tone.writeframes(b"".join(struct.pack("<h", int(4000 * math.sin(2 * math.pi * 440 * n / 44100)))
                                  for n in range(44100)))
    subprocess.run([str(folder / "test"), str(folder)], check=True, timeout=120)
