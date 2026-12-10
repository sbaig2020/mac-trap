import AppKit
import Carbon.HIToolbox

enum Zone: Equatable {
    case brightness, volume, timeline, cornerLeft, cornerRight, cornerBottomLeft, cornerBottomRight
}

/// Decides when a click on the trackpad is really an edge gesture, and drives it.
///
/// Rules:
///  - a gesture needs exactly one finger, which must have *landed* inside a zone
///  - it only begins on a physical click (mouse down), never on a hover or scroll
///  - the click, drags and release are swallowed so apps never see them
///  - sliding out of the strip ends the gesture
@MainActor
final class GestureEngine {
    static let shared = GestureEngine()

    var config = BrimConfig()

    private struct Slide {
        let zone: Zone
        let fingerID: Int32
        let anchor: CGPoint
        let onLeftSide: Bool
        var emitted = 0
    }

    private var slide: Slide?
    private var cornerDown: Zone?
    private(set) var isSwallowing = false

    private var pendingCorner: Zone?
    private var cornerClicks = 0
    private var cornerTimer: Timer?

    // MARK: - Zones

    func zone(for p: CGPoint) -> Zone? {
        let e = CGFloat(config.edgeWidth)
        let c = CGFloat(config.cornerSize)
        let b = CGFloat(config.bottomHeight)

        if p.y > 1 - c {
            if p.x < c, !config.corners.topLeft.isEmpty { return .cornerLeft }
            if p.x > 1 - c, !config.corners.topRight.isEmpty { return .cornerRight }
        }
        // Bottom corners belong to the timeline strip unless they have actions configured.
        if p.y < c {
            if p.x < c, !config.corners.bottomLeft.isEmpty { return .cornerBottomLeft }
            if p.x > 1 - c, !config.corners.bottomRight.isEmpty { return .cornerBottomRight }
        }
        if p.y < b { return .timeline }
        if p.x < e { return config.swapSides ? .volume : .brightness }
        if p.x > 1 - e { return config.swapSides ? .brightness : .volume }
        return nil
    }

    private func stillInside(_ p: CGPoint, _ s: Slide) -> Bool {
        let slack: CGFloat = 1.6 // a little forgiveness so a wobble doesn't cancel
        switch s.zone {
        case .timeline:
            return p.y < CGFloat(config.bottomHeight) * slack
        default:
            let e = CGFloat(config.edgeWidth) * slack
            return s.onLeftSide ? p.x < e : p.x > 1 - e
        }
    }

    // MARK: - Mouse events (from EventTap). Return true to swallow.

    func mouseDown() -> Bool {
        // A mouse-up can be lost if macOS disabled the tap mid-gesture. Don't stay stuck swallowing drags.
        if isSwallowing {
            log.notice("missed mouse-up, resetting stale gesture")
            reset()
        }
        guard config.enabled else { return false }
        let touches = TouchTracker.shared.snapshot()
        guard touches.count == 1,
              let t = touches.first,
              let z = zone(for: t.start),
              zone(for: t.current) == z
        else { return false }

        isSwallowing = true
        switch z {
        case .cornerLeft, .cornerRight, .cornerBottomLeft, .cornerBottomRight:
            cornerDown = z
        case .brightness, .volume, .timeline:
            slide = Slide(zone: z, fingerID: t.id, anchor: t.current, onLeftSide: t.current.x < 0.5)
            TouchTracker.shared.wantsFrames = true
            _ = CGAssociateMouseAndMouseCursorPosition(0) // freeze the pointer
            if z == .timeline { HUD.shared.show(scrubLabel(0)) }
        }
        return true
    }

    func mouseUp() -> Bool {
        guard isSwallowing else { return false }
        isSwallowing = false
        if slide != nil { endSlide(cancelled: false) }
        if let corner = cornerDown {
            cornerDown = nil
            registerCornerClick(corner)
        }
        return true
    }

    /// Stop whatever is going on (used when disabling or quitting).
    func reset() {
        if slide != nil { endSlide(cancelled: true) }
        cornerDown = nil
        isSwallowing = false
        _ = CGAssociateMouseAndMouseCursorPosition(1)
    }

    // MARK: - Sliding

    /// Called for every touch frame while a slide is active.
    func update() {
        guard var s = slide else { return }
        guard let t = TouchTracker.shared.snapshot().first(where: { $0.id == s.fingerID }) else {
            endSlide(cancelled: false) // finger lifted
            return
        }
        guard stillInside(t.current, s) else {
            endSlide(cancelled: true)
            return
        }

        let delta: CGFloat
        let step: CGFloat
        if s.zone == .timeline {
            delta = t.current.x - s.anchor.x
            step = CGFloat(config.scrubStepDistance)
        } else {
            delta = t.current.y - s.anchor.y
            step = CGFloat(config.stepDistance)
        }

        let target = Int(delta / step) // truncates toward zero
        let diff = target - s.emitted
        guard diff != 0 else { return }

        s.emitted = target
        slide = s
        apply(s.zone, steps: diff, total: target)
        if config.haptics { Haptics.tick() }
    }

    private func apply(_ zone: Zone, steps: Int, total: Int) {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let fine = flags.contains(.maskShift) && flags.contains(.maskAlternate)
        switch zone {
        case .volume:
            for _ in 0..<abs(steps) { SystemKeys.press(steps > 0 ? .soundUp : .soundDown, fine: fine) }
        case .brightness:
            for _ in 0..<abs(steps) { SystemKeys.press(steps > 0 ? .brightnessUp : .brightnessDown, fine: fine) }
        case .timeline:
            HUD.shared.show(scrubLabel(total))
        case .cornerLeft, .cornerRight, .cornerBottomLeft, .cornerBottomRight:
            break
        }
    }

    private func endSlide(cancelled: Bool) {
        guard let s = slide else { return }
        slide = nil
        TouchTracker.shared.wantsFrames = false
        _ = CGAssociateMouseAndMouseCursorPosition(1) // pointer comes back where it was

        guard s.zone == .timeline else { return }
        if cancelled || s.emitted == 0 {
            HUD.shared.hide()
            return
        }
        // The jump happens on release: one arrow key per step to the frontmost player.
        let code = CGKeyCode(s.emitted > 0 ? kVK_RightArrow : kVK_LeftArrow)
        for _ in 0..<abs(s.emitted) { SystemKeys.key(code) }
        HUD.shared.hide(after: 0.4)
    }

    private func scrubLabel(_ steps: Int) -> String {
        if steps == 0 { return "◀︎  scrub  ▶︎" }
        let seconds = Int((Double(abs(steps)) * config.scrubSecondsPerStep).rounded())
        return steps > 0 ? "▶︎▶︎  +\(seconds)s" : "◀︎◀︎  −\(seconds)s"
    }

    // MARK: - Corners

    private func actions(for corner: Zone) -> [String: ActionSpec] {
        switch corner {
        case .cornerLeft: config.corners.topLeft
        case .cornerRight: config.corners.topRight
        case .cornerBottomLeft: config.corners.bottomLeft
        default: config.corners.bottomRight
        }
    }

    private func registerCornerClick(_ corner: Zone) {
        if pendingCorner != corner { cornerClicks = 0 }
        pendingCorner = corner
        cornerClicks += 1
        cornerTimer?.invalidate()

        let maxCount = actions(for: corner).keys.compactMap { Int($0) }.max() ?? 1
        if cornerClicks >= maxCount {
            fireCorner() // nothing more to wait for
        } else {
            cornerTimer = Timer.scheduledTimer(withTimeInterval: config.clickWindow, repeats: false) { _ in
                MainActor.assumeIsolated { GestureEngine.shared.fireCorner() }
            }
        }
    }

    private func fireCorner() {
        cornerTimer?.invalidate()
        cornerTimer = nil
        guard let corner = pendingCorner else { return }
        let count = cornerClicks
        pendingCorner = nil
        cornerClicks = 0
        guard let action = actions(for: corner)[String(count)] else { return }
        if config.haptics { Haptics.tick() }
        ActionRunner.run(action)
    }
}
