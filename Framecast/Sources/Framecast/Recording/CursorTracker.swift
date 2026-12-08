import AppKit
import CoreMedia

/// Samples the mouse position and clicks during a recording. The editor uses this
/// for "follow the cursor" zooms, automatic zooms on clicks and click effects.
@MainActor
final class CursorTracker {
    private var timer: Timer?
    private var clickMonitor: Any?
    private(set) var track = CursorTrack()
    private let clock: RecordingClock
    /// Captured area in global coordinates (origin top-left of the main display).
    private let area: CGRect

    init(clock: RecordingClock, area: CGRect) {
        self.clock = clock
        self.area = area
    }

    func start() {
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.click() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }

    private func normalizedMouse() -> CGPoint? {
        guard area.width > 0, area.height > 0 else { return nil }
        // NSEvent.mouseLocation is bottom-left based on the main screen; convert to top-left.
        let loc = NSEvent.mouseLocation
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        let global = CGPoint(x: loc.x, y: mainHeight - loc.y)
        return CGPoint(x: (global.x - area.minX) / area.width, y: (global.y - area.minY) / area.height)
    }

    private func sample() {
        guard let t = clock.recordingTime(forHost: RecordingClock.hostNow)?.seconds,
              let p = normalizedMouse() else { return }
        if let last = track.samples.last, abs(last.x - p.x) < 0.0005, abs(last.y - p.y) < 0.0005, t - last.t < 0.5 {
            return
        }
        track.samples.append(CursorSample(t: t, x: p.x, y: p.y))
    }

    private func click() {
        guard let t = clock.recordingTime(forHost: RecordingClock.hostNow)?.seconds,
              let p = normalizedMouse(),
              (0...1).contains(p.x), (0...1).contains(p.y) else { return }
        track.clicks.append(ClickEvent(t: t, x: p.x, y: p.y))
    }
}
