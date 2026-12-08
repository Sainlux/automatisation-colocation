import Foundation
import AVFoundation

enum ExportResolution: Int, CaseIterable, Identifiable {
    case p720 = 720, p1080 = 1080, p1440 = 1440, p2160 = 2160
    var id: Int { rawValue }
    var label: String { self == .p2160 ? "4K" : "\(rawValue)p" }
}

enum ExportCodec: String, CaseIterable, Identifiable {
    case h264 = "H.264", hevc = "HEVC"
    var id: String { rawValue }
    var preset: String { self == .hevc ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality }
}

struct ExportSettings {
    var resolution: ExportResolution = .p1080
    var codec: ExportCodec = .h264
    var frameRate: Int32 = 60
}

enum Exporter {
    enum ExportError: LocalizedError {
        case cannotCreateSession
        case failed(String)
        var errorDescription: String? {
            switch self {
            case .cannotCreateSession: "Couldn't start the export."
            case .failed(let message): message
            }
        }
    }

    static func renderSize(edit: EditState, info: RecordingInfo, resolution: ExportResolution) -> CGSize {
        let base = edit.aspect.baseSize(screenAspect: info.screenAspect)
        let f = Double(resolution.rawValue) / 1080
        return CGSize(width: (base.width * f).evenRounded, height: (base.height * f).evenRounded)
    }

    /// Exports an MP4. `progress` is called on the main actor with values 0...1.
    static func export(built: BuiltComposition, edit: EditState, info: RecordingInfo, cursor: CursorTrack,
                       settings: ExportSettings, to url: URL,
                       progress: @escaping @MainActor (Double) -> Void) async throws {
        try? FileManager.default.removeItem(at: url)
        guard let session = AVAssetExportSession(asset: built.composition, presetName: settings.codec.preset) else {
            throw ExportError.cannotCreateSession
        }
        let size = renderSize(edit: edit, info: info, resolution: settings.resolution)
        session.videoComposition = built.videoComposition(edit: edit, info: info, cursor: cursor,
                                                          renderSize: size, frameRate: settings.frameRate)
        session.audioMix = built.audioMix(edit.audio)
        session.outputURL = url
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true

        let poller = Task { @MainActor in
            while !Task.isCancelled {
                progress(Double(session.progress))
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
        defer { poller.cancel() }

        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                session.exportAsynchronously { continuation.resume() }
            }
        } onCancel: {
            session.cancelExport()
        }

        switch session.status {
        case .completed:
            await progress(1)
        case .cancelled:
            throw CancellationError()
        default:
            throw ExportError.failed(session.error?.localizedDescription ?? "The export failed.")
        }
    }
}
