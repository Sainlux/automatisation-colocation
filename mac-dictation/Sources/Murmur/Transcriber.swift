import Foundation
import WhisperKit

/// Wraps WhisperKit. Models are downloaded once (from Hugging Face) into
/// ~/Library/Application Support/Murmur/models and reused from disk afterwards.
actor Transcriber {
    private var pipe: WhisperKit?
    private(set) var loadedModel: String?
    private var wantedModel: String?

    static var modelsDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Murmur/models", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// - Parameter onProgress: download progress, 0…1. Not called when the model is already on disk.
    func load(model: String, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        wantedModel = model
        if loadedModel == model, pipe != nil { return }
        pipe = nil
        loadedModel = nil

        // A model that loaded once is reopened from its folder, without asking the network.
        let folderKey = "modelFolder.\(model)"
        if let saved = UserDefaults.standard.string(forKey: folderKey),
           FileManager.default.fileExists(atPath: saved),
           let ready = try? await open(model: model, folder: saved) {
            guard wantedModel == model else { throw CancellationError() }
            pipe = ready
            loadedModel = model
            return
        }

        let folder = try await download(model, onProgress: onProgress)
        let ready = try await open(model: model, folder: folder.path)
        // Another model may have been chosen during the download.
        guard wantedModel == model else { throw CancellationError() }
        pipe = ready
        loadedModel = model
        UserDefaults.standard.set(folder.path, forKey: folderKey)
    }

    /// The library sometimes fails while filing a finished 1 GB file. Files already complete are
    /// kept between attempts, so trying again only fetches what is missing.
    private func download(_ model: String, onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        var attempt = 1
        while true {
            do {
                return try await WhisperKit.download(variant: model, downloadBase: Self.modelsDirectory,
                                                     progressCallback: { onProgress($0.fractionCompleted) })
            } catch {
                NSLog("Murmur download attempt \(attempt) failed: \(error)")
                guard attempt < 3, wantedModel == model, !Task.isCancelled else { throw error }
                attempt += 1
                try await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func open(model: String, folder: String) async throws -> WhisperKit {
        let config = WhisperKitConfig(model: model, downloadBase: Self.modelsDirectory)
        config.modelFolder = folder
        config.verbose = false
        config.prewarm = true
        config.load = true
        config.download = false
        return try await WhisperKit(config)
    }

    func transcribe(_ samples: [Float], language: String?) async throws -> String {
        guard let pipe else {
            throw NSError(domain: "Murmur", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Le modèle vocal n'est pas encore chargé."])
        }
        var options = DecodingOptions()
        options.task = .transcribe
        options.language = language
        options.detectLanguage = (language == nil)
        options.skipSpecialTokens = true
        options.withoutTimestamps = true
        options.chunkingStrategy = .vad

        let results = try await pipe.transcribe(audioArray: samples, decodeOptions: options)
        let text = results.map(\.text).joined(separator: " ")
        return Self.tidy(text)
    }

    /// Removes Whisper artifacts like "[BLANK_AUDIO]" / "(music)" and collapses whitespace.
    static func tidy(_ text: String) -> String {
        var t = text.replacingOccurrences(of: #"\[[^\]]*\]"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\((?i:music|silence|applause|inaudible|musique|applaudissements)\)"#,
                                   with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
