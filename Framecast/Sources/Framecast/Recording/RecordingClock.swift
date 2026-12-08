import Foundation
import CoreMedia

/// One clock shared by every capture source (screen, camera, microphone, cursor).
///
/// All capture APIs timestamp their buffers on the host clock. The clock maps those
/// host timestamps onto a single "recording time" that starts at zero and skips
/// paused intervals, so every file the recorder writes lines up exactly.
final class RecordingClock: @unchecked Sendable {
    private let lock = NSLock()
    private var start: CMTime?
    private var pauses: [(start: CMTime, end: CMTime?)] = []

    static var hostNow: CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

    func begin() {
        lock.lock(); defer { lock.unlock() }
        start = Self.hostNow
        pauses = []
    }

    func pause() {
        lock.lock(); defer { lock.unlock() }
        guard start != nil, pauses.last?.end != nil || pauses.isEmpty else { return }
        pauses.append((Self.hostNow, nil))
    }

    func resume() {
        lock.lock(); defer { lock.unlock() }
        guard let last = pauses.last, last.end == nil else { return }
        pauses[pauses.count - 1].end = Self.hostNow
    }

    var isPaused: Bool {
        lock.lock(); defer { lock.unlock() }
        return pauses.last.map { $0.end == nil } ?? false
    }

    /// Recording time for a host timestamp, or nil if the buffer must be dropped
    /// (captured before the recording started, or while paused).
    func recordingTime(forHost t: CMTime) -> CMTime? {
        lock.lock(); defer { lock.unlock() }
        guard let start, t.isValid, t >= start else { return nil }
        var offset = CMTimeSubtract(t, start)
        for pause in pauses {
            guard t >= pause.start else { break }
            guard let end = pause.end, t >= end else { return nil }
            offset = CMTimeSubtract(offset, CMTimeSubtract(end, pause.start))
        }
        return offset
    }

    /// Current recording time (excluding pauses).
    var elapsed: Double {
        let now = Self.hostNow
        lock.lock()
        let isPausedNow = pauses.last.map { $0.end == nil } ?? false
        let pauseStart = pauses.last?.start
        lock.unlock()
        if isPausedNow, let pauseStart {
            // Time just before the pause began.
            return recordingTime(forHost: CMTimeSubtract(pauseStart, CMTime(value: 1, timescale: 1000)))?.seconds ?? 0
        }
        return recordingTime(forHost: now)?.seconds ?? 0
    }
}
