import AVFoundation
import MediaPlayer
import Photos
import SwiftUI
import UniformTypeIdentifiers

enum VideoAudioMode: String, Codable, Sendable {
    case microphone, music, both

    var usesMicrophone: Bool { self != .music }
    var usesMusic: Bool { self != .microphone }
}

// Only user-selected, readable audio can be included in the exported movie.
struct MusicLibraryPicker: UIViewControllerRepresentable {
    var onPick: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }
    func makeUIViewController(context: Context) -> MPMediaPickerController {
        let picker = MPMediaPickerController(mediaTypes: .music)
        picker.allowsPickingMultipleItems = false
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: MPMediaPickerController, context: Context) {}

    final class Coordinator: NSObject, MPMediaPickerControllerDelegate {
        let onPick: (URL?) -> Void
        init(onPick: @escaping (URL?) -> Void) { self.onPick = onPick }
        func mediaPickerDidCancel(_ mediaPicker: MPMediaPickerController) { onPick(nil) }
        func mediaPicker(_ mediaPicker: MPMediaPickerController, didPickMediaItems items: MPMediaItemCollection) {
            guard let item = items.items.first, !item.hasProtectedAsset else { onPick(nil); return }
            onPick(item.assetURL)
        }
    }
}

enum VideoAudioExporter {
    enum Failure: LocalizedError {
        case unavailable, export
        var errorDescription: String? {
            switch self {
            case .unavailable: return "No se puede leer esta pista. Elige un archivo de audio sin protección."
            case .export: return "No se pudo preparar el video."
            }
        }
    }

    static func export(video: URL, music: URL?, mode: VideoAudioMode) async throws -> URL {
        guard mode.usesMusic, let music else { return video }
        let source = AVURLAsset(url: video)
        let song = AVURLAsset(url: music)
        guard let videoTrack = try await source.loadTracks(withMediaType: .video).first,
              let musicTrack = try await song.loadTracks(withMediaType: .audio).first else {
            throw Failure.unavailable
        }
        let duration = try await source.load(.duration)
        let songDuration = try await song.load(.duration)
        guard duration.isNumeric, songDuration.isNumeric, songDuration > .zero else { throw Failure.unavailable }
        let composition = AVMutableComposition()
        guard let picture = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let soundtrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw Failure.export }
        let range = CMTimeRange(start: .zero, duration: duration)
        try picture.insertTimeRange(range, of: videoTrack, at: .zero)
        picture.preferredTransform = try await videoTrack.load(.preferredTransform)
        var offset = CMTime.zero
        while offset < duration {
            let length = CMTimeMinimum(songDuration, CMTimeSubtract(duration, offset))
            guard length > .zero else { throw Failure.unavailable }
            try soundtrack.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: musicTrack, at: offset)
            offset = CMTimeAdd(offset, length)
        }
        var mixParams: [AVAudioMixInputParameters] = []
        let musicMix = AVMutableAudioMixInputParameters(track: soundtrack)
        musicMix.setVolume(mode == .both ? 0.35 : 1, at: .zero)
        mixParams.append(musicMix)
        if mode == .both {
            guard let micTrack = try await source.loadTracks(withMediaType: .audio).first,
                  let mic = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw Failure.unavailable }
            let micRange = try await micTrack.load(.timeRange)
            let usable = CMTimeRangeGetIntersection(range, otherRange: micRange)
            guard usable.isValid, usable.duration > .zero else { throw Failure.unavailable }
            try mic.insertTimeRange(usable, of: micTrack, at: usable.start)
            let micMix = AVMutableAudioMixInputParameters(track: mic)
            micMix.setVolume(0.8, at: .zero)
            mixParams.append(micMix)
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = mixParams
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)
        else { throw Failure.export }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
        exporter.audioMix = mix
        if #available(iOS 18.0, *) {
            try await exporter.export(to: output, as: .mov)
        } else {
            exporter.outputURL = output
            exporter.outputFileType = .mov
            await exporter.export()
        }
        guard exporter.status == .completed else { throw exporter.error ?? Failure.export }
        return output
    }

    static func copyMusic(_ url: URL) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A)
        else { throw Failure.unavailable }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("m4a")
        if #available(iOS 18.0, *) { try await exporter.export(to: output, as: .m4a) }
        else {
            exporter.outputURL = output
            exporter.outputFileType = .m4a
            await exporter.export()
        }
        guard exporter.status == .completed else { throw exporter.error ?? Failure.export }
        return output
    }

    static func save(_ url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw Failure.export }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }
}
