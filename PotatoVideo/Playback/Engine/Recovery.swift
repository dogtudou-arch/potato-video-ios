import AVFoundation
import Combine

// Time without progress is a reason to offer help, not permission to pause
// playback, throw away a buffering item, or change the user's position.
struct OfflinePlaybackRecovery {
    private var lastPosition: Double?
    private var since: Double?

    mutating func suspend() { self = Self() }

    mutating func needsHelp(now: Double, position: Double?, failed: Bool) -> Bool {
        if failed { return true }
        if let position, position.isFinite {
            if let lastPosition, abs(position - lastPosition) > 0.04 { since = now }
            lastPosition = position
        }
        if since == nil { since = now }
        return now - (since ?? now) >= 12
    }
}


// A network stall is not a user pause. Let AVPlayer fill short gaps, try
// usable buffered frames once, and only reopen a dead stream once per stall.
struct StreamRecovery {
    enum Action: Equatable { case wait, resume, reconnect, offerRetry }
    private var lastTime: Double?
    private var lastEnd: Double = 0
    private var stalledSince: Double?
    private var idleSince: Double?
    private var failureSince: Double?
    private var triedPlaying = false
    private var retriedAt: Double?

    mutating func suspend() {
        let retry = retriedAt
        self = Self()
        retriedAt = retry
    }

    mutating func sample(now: Double, position: Double, ahead: Double, failed: Bool,
                         waiting: Bool, canResume: Bool) -> Action {
        guard position.isFinite, position >= 0 else { return .wait }
        if let retry = retriedAt, position >= retry + 15 { retriedAt = nil }
        if lastTime == nil || abs(position - (lastTime ?? position)) > 0.05 {
            stalledSince = now
            idleSince = now
            lastTime = position
            lastEnd = position + ahead
            triedPlaying = false
        }
        if position + ahead > lastEnd + 0.05 {
            lastEnd = position + ahead
            idleSince = now
        }
        if failed {
            if failureSince == nil { failureSince = now }
        } else {
            failureSince = nil
        }
        let stalled = now - (stalledSince ?? now)
        // After foregrounding, the player can still report .playing with
        // a frozen clock. Give the buffered item one chance to move again.
        if !failed, canResume, ahead >= 4, stalled >= (waiting ? 3 : 4), !triedPlaying {
            triedPlaying = true
            // A late seek can make the existing buffer playable at the
            // timeout boundary. Give the player time to actually resume.
            idleSince = now
            return .resume
        }
        // Growing ranges mean the existing request is still working. A
        // terminal AVPlayer error cannot recover by just waiting for data.
        let timeout: Double = triedPlaying && ahead >= 4 ? 6 : 18
        let dead = failed ? now - (failureSince ?? now) >= 2 : now - (idleSince ?? now) >= timeout
        guard dead else { return .wait }
        if retriedAt != nil || (!failed && ahead >= 4) { return .offerRetry }
        retriedAt = position
        suspend()
        return .reconnect
    }
}
