import Foundation
import AVFoundation
import AppKit
import Combine

/// Keeps track of recordings saved in ~/Movies/Framecast.
@MainActor
final class ProjectStore: ObservableObject {
    struct Entry: Identifiable, Hashable {
        let bundle: ProjectBundle
        let name: String
        let createdAt: Date
        let duration: Double
        var id: URL { bundle.url }
    }

    @Published private(set) var entries: [Entry] = []

    let root: URL

    init() {
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies")
        root = movies.appendingPathComponent("Framecast", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        reload()
    }

    func reload() {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        entries = urls
            .filter { $0.pathExtension == "framecast" }
            .compactMap { url in
                let bundle = ProjectBundle(url: url)
                guard let project = try? bundle.load() else { return nil }
                return Entry(bundle: bundle, name: project.name,
                             createdAt: project.info.createdAt, duration: project.info.duration)
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    func makeNewBundle() throws -> ProjectBundle {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let name = "Recording \(formatter.string(from: Date()))"
        let url = root.appendingPathComponent(name).appendingPathExtension("framecast")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return ProjectBundle(url: url)
    }

    func rename(_ entry: Entry, to newName: String) {
        guard var project = try? entry.bundle.load() else { return }
        project.name = newName
        try? entry.bundle.save(project)
        reload()
    }

    func delete(_ entry: Entry) {
        try? FileManager.default.trashItem(at: entry.bundle.url, resultingItemURL: nil)
        reload()
    }

    /// Writes a thumbnail of the first second of the screen recording.
    nonisolated static func writeThumbnail(for bundle: ProjectBundle) async {
        let asset = AVURLAsset(url: bundle.screenMovie)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        guard let result = try? await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)) else { return }
        let rep = NSBitmapImageRep(cgImage: result.image)
        if let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) {
            try? data.write(to: bundle.thumbnail)
        }
    }
}
