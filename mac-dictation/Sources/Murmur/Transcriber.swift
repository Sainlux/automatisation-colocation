import Foundation
import WhisperKit

/// Wraps WhisperKit. Models are downloaded once (from Hugging Face) into
/// ~/Library/Application Support/Murmur/models and run fully offline afterwards.
actor Transcriber {
    private var pipe: WhisperKit?
    private(set) var loadedModel: String?

    static var modelsDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Murmur/models", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var isReady: Bool { pipe != nil }

    func load(model: String) async throws {
        if loadedModel == model, pipe != nil { return }
        pipe = nil
        let config = WhisperKitConfig(model: model, downloadBase: Self.modelsDirectory)
        config.verbose = false
        config.prewarm = true
        config.load = true
        config.download = true
        pipe = try await WhisperKit(config)
        loadedModel = model
    }

    func transcribe(_ samples: [Float], language: String?) async throws -> String {
        guard let pipe else {
            throw NSError(domain: "Murmur", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Speech model is not loaded yet."])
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
        t = t.replacingOccurrences(of: #"\((?i:music|silence|applause|inaudible)\)"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
