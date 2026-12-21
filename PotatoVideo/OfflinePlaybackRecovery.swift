// Drive recovery from elapsed time and the media clock. AVPlayer can report
// "playing" while the playhead has stopped, or never complete a seek.
struct OfflinePlaybackRecovery {
    enum Action: Equatable { case none, resume, reopen, stop }

    private var lastPosition: Double?
    private var since: Double?
    private var nudged = false
    private var reopened = false
    private var movingSince: Double?

    mutating func suspend() {
        since = nil
        lastPosition = nil
        movingSince = nil
        nudged = false
    }

    // Pass nil while seeking so that the old item's playhead, a jump to zero
    // or a seek completion can't masquerade as sustained playback.
    mutating func observe(now: Double, position: Double?, failed: Bool) -> Action {
        if !failed, let position, position.isFinite {
            if let lastPosition, position > lastPosition + 0.04 {
                if movingSince == nil { movingSince = now }
                if let movingSince, now - movingSince >= 5 { reopened = false }
                since = now
                nudged = false
            } else {
                movingSince = nil
            }
            lastPosition = position
        } else {
            lastPosition = nil
            movingSince = nil
        }
        if since == nil { since = now }
        let stalled = now - (since ?? now)
        if failed || stalled >= 6 {
            if reopened { return .stop }
            reopened = true
            suspend()
            return .reopen
        }
        if stalled >= 2.5, !nudged, position != nil {
            nudged = true
            return .resume
        }
        return .none
    }
}
