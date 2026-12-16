import AppKit

/// The playing song's progress as a thin bar along the bottom of the Dock icon (off by
/// default). It is redrawn every 5 seconds, and only while a song plays, so it costs next to
/// nothing; with the setting off there is no timer at all.
@MainActor
final class DockProgress {
    static let shared = DockProgress()
    private var timer: Timer?
    private let view = DockProgressView()
    private var lastFraction: Double = -1

    func refresh() {
        let enabled = AppModel.shared.settings.dockProgress
        if enabled, timer == nil {
            let timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
                MainActor.assumeIsolated { DockProgress.shared.update() }
            }
            timer.tolerance = 1
            self.timer = timer
            NSApp.dockTile.contentView = view
            update()
        } else if !enabled, timer != nil {
            timer?.invalidate()
            timer = nil
            NSApp.dockTile.contentView = nil
            NSApp.dockTile.display()
            lastFraction = -1
        }
    }

    /// The fraction to show, or nil for none (nothing playing, or paused at the start).
    static func fraction(position: Double, duration: Double, hasSong: Bool) -> Double? {
        guard hasSong, duration > 0 else { return nil }
        return min(1, max(0, position / duration))
    }

    func update() {
        let player = AppModel.shared.player
        let fraction = Self.fraction(position: player.position, duration: player.duration, hasSong: player.currentSong != nil)
        let value = fraction ?? -1
        // Paused: the bar stays where it is and nothing is redrawn.
        guard abs(value - lastFraction) > 0.001 else { return }
        lastFraction = value
        view.fraction = fraction
        NSApp.dockTile.display()
    }
}

final class DockProgressView: NSView {
    var fraction: Double?

    override func draw(_ dirtyRect: NSRect) {
        NSApp.applicationIconImage?.draw(in: bounds)
        guard let fraction else { return }
        let inset = bounds.width * 0.14
        let height = max(6, bounds.height * 0.07)
        let track = NSRect(x: inset, y: bounds.height * 0.1, width: bounds.width - inset * 2, height: height)
        NSColor.black.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: track, xRadius: height / 2, yRadius: height / 2).fill()
        var filled = track.insetBy(dx: 1.5, dy: 1.5)
        filled.size.width = max(filled.height, filled.width * fraction)
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: filled, xRadius: filled.height / 2, yRadius: filled.height / 2).fill()
    }
}
