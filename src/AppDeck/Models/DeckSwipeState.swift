import AppKit
import Observation

/// Translation in page widths relative to the selected page. The page index
/// can change on release without moving either page by a single pixel.
@MainActor @Observable
final class DeckSwipeState {
    private(set) var offset: CGFloat = 0
    private(set) var isSwiping = false
    private(set) var departure: Int?

    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var origin: CGFloat = 0
    @ObservationIgnored private var startTime: CFTimeInterval = 0
    @ObservationIgnored private var frequency: CGFloat = 0
    @ObservationIgnored private var initialRate: CGFloat = 0

    func begin() {
        stop()
        origin = offset
        isSwiping = true
    }

    func track(_ translation: CGFloat, page: Int, count: Int) {
        if !isSwiping { begin() }
        // Invert the edge resistance when a new gesture catches a rebound.
        let atEdge = (page == 0 && origin > 0) || (page == count - 1 && origin < 0)
        let start = atEdge ? origin / max(0.001, 0.36 - 2.8 * abs(origin)) : origin
        let raw = start + translation
        if (page == 0 && raw > 0) || (page == count - 1 && raw < 0) {
            offset = raw * 0.36 / (1 + abs(raw) * 2.8)
        } else {
            offset = min(max(raw, -1), 1)
        }
    }

    func settle(from page: Int, to destination: Int, velocity: CGFloat) {
        stop()
        isSwiping = false
        let remaining = offset + CGFloat(destination - page)
        guard abs(remaining) > 0.0001, abs(destination - page) <= 1,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let screen = window?.screen ?? NSScreen.main else {
            offset = 0
            return
        }
        departure = page
        origin = remaining
        offset = remaining
        // Critically damped motion. Shorter throws settle more quickly.
        // Bound the incoming velocity so the track cannot pass its target.
        frequency = 12.6 / sqrt(min(1, max(0.25, abs(remaining))))
        initialRate = min(frequency, max(0, velocity / remaining))
        startTime = CACurrentMediaTime()
        let display = screen.displayLink(target: self, selector: #selector(advance(_:)))
        link = display
        display.add(to: .main, forMode: .common)
    }

    @objc private func advance(_ sender: CADisplayLink) {
        let t = max(0, sender.targetTimestamp - startTime)
        let residual = origin * (1 + (frequency - initialRate) * t) * exp(-frequency * t)
        if abs(residual) < 0.0004 {
            reset()
        } else {
            offset = residual
        }
    }

    private func stop() {
        link?.invalidate()
        link = nil
        departure = nil
    }

    func reset() {
        stop()
        offset = 0
        isSwiping = false
    }
}
