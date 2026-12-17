import AVFoundation
import CoreImage
import Foundation
import CoreTransferable
import UniformTypeIdentifiers
import PhotosUI

struct VideoColorProfile: Codable, Equatable, Sendable {
    var exposure: Double
    var grainScale: Double
    var warmth: Double
    var medianLuma: Double
    var meanWarmth: Double

    init(_ profile: AdaptiveProfile) {
        exposure = profile.exposure
        grainScale = profile.grainScale
        warmth = profile.warmthCorrection
        medianLuma = profile.medianLuma
        meanWarmth = profile.meanWarmth
    }

    var adaptive: AdaptiveProfile {
        AdaptiveProfile(scene: .fixed, exposure: exposure, grainScale: grainScale,
                        warmthCorrection: warmth, medianLuma: medianLuma, meanWarmth: meanWarmth)
    }
}

struct VideoEdits: Codable, Equatable, Sendable {
    var recipe = EditRecipe()
    var start = 0.0
    var end = 1.0
    var speed = 1.0
    var volume = 1.0
    var musicVolume = 1.0
    var format: SocialRatio = .original
    var profile: VideoColorProfile? = nil
}

struct VideoProject: Codable, Identifiable, Sendable {
    var id = UUID()
    var created = Date()
    var edits = VideoEdits()
    var versions: [String] = []
    var audioMode: VideoAudioMode? = nil
}

actor VideoProjectStore {
    static let shared = VideoProjectStore()
    private var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VintageCamVideos", isDirectory: true)
    }
    private func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    func original(_ id: UUID) -> URL {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(id), includingPropertiesForKeys: nil)) ?? []
        return files.first(where: { $0.deletingPathExtension().lastPathComponent == "original" })
            ?? folder(id).appendingPathComponent("original.mov")
    }
    private func write(_ project: VideoProject) throws {
        try JSONEncoder().encode(project).write(to: folder(project.id).appendingPathComponent("project.json"), options: .atomic)
    }
    func music(_ id: UUID) -> URL? {
        let url = folder(id).appendingPathComponent("music.m4a")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    func create(from source: URL, recipe: EditRecipe = EditRecipe(),
                profile: VideoColorProfile? = nil, music: URL? = nil,
                audioMode: VideoAudioMode? = nil) throws -> VideoProject {
        var project = VideoProject()
        project.audioMode = audioMode
        if audioMode == .both { project.edits.volume = 0.8; project.edits.musicVolume = 0.35 }
        project.edits.profile = profile
        project.edits.recipe = recipe
        project.edits.format = recipe.crop.ratio
        project.edits.recipe.crop = CropSettings()
        let fm = FileManager.default
        try fm.createDirectory(at: folder(project.id), withIntermediateDirectories: true,
                               attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        do {
            let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension
            try fm.copyItem(at: source, to: folder(project.id).appendingPathComponent("original").appendingPathExtension(ext))
            if let music { try fm.copyItem(at: music, to: folder(project.id).appendingPathComponent("music.m4a")) }
            try write(project)
        } catch {
            try? fm.removeItem(at: folder(project.id))
            throw error
        }
        return project
    }
    func list() -> [VideoProject] {
        let directories = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return directories.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("project.json")) else { return nil }
            return try? JSONDecoder().decode(VideoProject.self, from: data)
        }.sorted { $0.created > $1.created }
    }
    func update(_ id: UUID, edits: VideoEdits) throws {
        let url = folder(id).appendingPathComponent("project.json")
        var project = try JSONDecoder().decode(VideoProject.self, from: Data(contentsOf: url))
        project.edits = edits
        try write(project)
    }
    func addVersion(_ id: UUID, from source: URL, edits: VideoEdits) throws -> URL {
        let url = folder(id).appendingPathComponent("project.json")
        var project = try JSONDecoder().decode(VideoProject.self, from: Data(contentsOf: url))
        let name = UUID().uuidString + ".mov"
        let destination = folder(id).appendingPathComponent(name)
        try FileManager.default.copyItem(at: source, to: destination)
        project.edits = edits
        project.versions.append(name)
        do { try write(project) }
        catch { try? FileManager.default.removeItem(at: destination); throw error }
        return destination
    }
    func version(_ id: UUID, name: String) -> URL { folder(id).appendingPathComponent(name) }
}

enum VideoRender {
    struct Prepared {
        let asset: AVMutableComposition
        let video: AVMutableVideoComposition
        let mix: AVAudioMix?
    }

    static func prepare(_ url: URL, music: URL? = nil, edits: VideoEdits, preview: Bool) async throws -> Prepared {
        let source = AVURLAsset(url: url)
        guard let input = try await source.loadTracks(withMediaType: .video).first else {
            throw VideoAudioExporter.Failure.export
        }
        let duration = try await source.load(.duration)
        guard duration.isNumeric, duration > .zero else { throw VideoAudioExporter.Failure.export }
        let seconds = duration.seconds
        let start = min(max(0, edits.start), 0.999)
        let end = min(1, max(start + 0.001, edits.end))
        let range = CMTimeRange(start: CMTime(seconds: seconds * start, preferredTimescale: 600),
                                end: CMTime(seconds: seconds * end, preferredTimescale: 600))
        guard range.duration > .zero else { throw VideoAudioExporter.Failure.export }
        let composition = AVMutableComposition()
        guard let picture = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw VideoAudioExporter.Failure.export }
        try picture.insertTimeRange(range, of: input, at: .zero)
        let transform = try await input.load(.preferredTransform)
        picture.preferredTransform = transform
        var mixInputs: [AVAudioMixInputParameters] = []
        if let audio = try await source.loadTracks(withMediaType: .audio).first,
           let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let audioRange = CMTimeRangeGetIntersection(range, otherRange: try await audio.load(.timeRange))
            if audioRange.isValid && audioRange.duration > .zero {
                try track.insertTimeRange(audioRange, of: audio, at: CMTimeSubtract(audioRange.start, range.start))
                let parameters = AVMutableAudioMixInputParameters(track: track)
                parameters.setVolume(Float(min(1, max(0, edits.volume))), at: .zero)
                mixInputs.append(parameters)
            }
        }
        if let music {
            let song = AVURLAsset(url: music)
            guard let audio = try await song.loadTracks(withMediaType: .audio).first,
                  let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw VideoAudioExporter.Failure.unavailable }
            let length = try await song.load(.duration)
            guard length.isNumeric, length > .zero else { throw VideoAudioExporter.Failure.unavailable }
            var offset = CMTime.zero
            var songOffset = CMTime(seconds: range.start.seconds.truncatingRemainder(dividingBy: length.seconds), preferredTimescale: 600)
            if songOffset >= length { songOffset = .zero }
            while offset < range.duration {
                let part = CMTimeMinimum(CMTimeSubtract(length, songOffset), CMTimeSubtract(range.duration, offset))
                guard part > .zero else { throw VideoAudioExporter.Failure.unavailable }
                try track.insertTimeRange(CMTimeRange(start: songOffset, duration: part), of: audio, at: offset)
                offset = CMTimeAdd(offset, part)
                songOffset = .zero
            }
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.setVolume(Float(min(1, max(0, edits.musicVolume))), at: .zero)
            mixInputs.append(parameters)
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = mixInputs
        composition.scaleTimeRange(CMTimeRange(start: .zero, duration: range.duration),
                                   toDuration: CMTimeMultiplyByFloat64(range.duration, multiplier: 1 / min(4, max(0.25, edits.speed))))
        let natural = try await input.load(.naturalSize)
        let oriented = CGRect(origin: .zero, size: natural).applying(transform).standardized.size
        let crop = CropSettings(ratio: edits.format)
        let bounds = crop.rect(in: CGRect(origin: .zero, size: oriented))
        let socialCap: CGFloat
        switch edits.format {
        case .original: socialCap = 3840
        case .portrait: socialCap = 1350
        case .square: socialCap = 1080
        case .story: socialCap = 1920
        }
        let cap = preview ? min(720, socialCap) : socialCap
        let scale = min(1, cap / max(1, max(bounds.width, bounds.height)))
        let size = CGSize(width: max(2, floor(bounds.width * scale / 2) * 2),
                          height: max(2, floor(bounds.height * scale / 2) * 2))
        var recipe = edits.recipe
        recipe.crop = CropSettings()
        let renderRecipe = recipe
        let profile = edits.profile?.adaptive ?? .fixed
        let video = AVMutableVideoComposition(asset: composition, applyingCIFiltersWithHandler: { request in
            autoreleasepool {
                let image = request.sourceImage
                let rect = CropSettings(ratio: edits.format).rect(in: image.extent)
                let framed = image.cropped(to: rect).transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
                let scaled = framed.transformed(by: CGAffineTransform(scaleX: size.width / max(1, rect.width),
                                                                       y: size.height / max(1, rect.height)))
                let graded = PhotoFilter.grade(scaled, recipe: renderRecipe, profile: profile, textureScale: 0.6)
                request.finish(with: graded.cropped(to: CGRect(origin: .zero, size: size)), context: nil)
            }
        })
        video.renderSize = size
        let fps = try await input.load(.nominalFrameRate)
        let rate = fps.isFinite && fps >= 1 ? min(60, Int32(fps.rounded())) : 30
        video.frameDuration = CMTime(value: 1, timescale: rate)
        return Prepared(asset: composition, video: video, mix: mixInputs.isEmpty ? nil : mix)
    }

    static func export(_ url: URL, music: URL? = nil, edits: VideoEdits) async throws -> URL {
        let prepared = try await prepare(url, music: music, edits: edits, preview: false)
        guard let exporter = AVAssetExportSession(asset: prepared.asset, presetName: AVAssetExportPresetHighestQuality)
        else { throw VideoAudioExporter.Failure.export }
        exporter.videoComposition = prepared.video
        exporter.audioMix = prepared.mix
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
        if #available(iOS 18.0, *) { try await exporter.export(to: output, as: .mov) }
        else {
            exporter.outputURL = output
            exporter.outputFileType = .mov
            await exporter.export()
        }
        guard exporter.status == .completed else { throw exporter.error ?? VideoAudioExporter.Failure.export }
        return output
    }
}

struct ImportedVideo: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { item in
            SentTransferredFile(item.url)
        } importing: { file in
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(file.file.pathExtension.isEmpty ? "mov" : file.file.pathExtension)
            try FileManager.default.copyItem(at: file.file, to: destination)
            return Self(url: destination)
        }
    }
}
