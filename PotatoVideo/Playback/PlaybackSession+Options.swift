import AVFoundation
import Foundation

extension PlaybackSession {
    enum Option {
        static let speed = "player.speed-v1"
        static let autoplay = "player.autoplay-v1"
    }

    var introSeconds: Int { trim.intro }
    var outroSeconds: Int { trim.outro }
    var playbackSpeed: Float { transport.speed }

    var canAdvance: Bool {
        autoplayEnabled && sleepMinutes != -1 && (sleepDeadline.map { $0 > Date() } ?? true)
    }

    var playbackEnd: Double {
        ignoreOutro ? duration : trim.end(duration)
    }

    func setSkip(intro: Int, outro: Int) {
        let value = EpisodeTrim(intro: min(300, max(0, intro)), outro: min(300, max(0, outro)))
        guard trim != value else { return }
        trim = value
        if value == EpisodeTrim() {
            preferences.removeObject(forKey: trimKey)
        } else {
            preferences.set([value.intro, value.outro], forKey: trimKey)
        }
        ignoreOutro = false
        transport.nextBuffer.reset()
        // Apply only after closing the panel. Slider adjustments themselves
        // must not cause repeated seeks or advance to another episode.
        needsIntroCheck = true
    }

    func setSpeed(_ value: Float) {
        guard value.isFinite, value >= 0.5, value <= 3 else { return }
        transport.setSpeed(value)
        preferences.set(value, forKey: Option.speed)
    }

    func setSleep(minutes: Int, now: Date = Date()) {
        guard [-1, 0, 15, 30, 45, 60, 90].contains(minutes) else { return }
        sleepMinutes = minutes
        sleepDeadline = minutes > 0 ? now.addingTimeInterval(Double(minutes) * 60) : nil
        if minutes == -1 {
            pendingAutoplay = nil
            transport.nextBuffer.reset()
        }
    }

    @discardableResult func expireSleepIfNeeded(now: Date = Date()) -> Bool {
        guard let deadline = sleepDeadline, now >= deadline else { return false }
        setSleep(minutes: 0)
        pendingAutoplay = nil
        switchTask?.cancel()
        transport.pause()
        rememberPosition()
        showSpinner = false
        presentation.keepVisible()
        presentation.flash("定时已到，已暂停播放", duration: 2_000_000_000)
        return true
    }

    // An explicit seek back to the opening or into the credits always wins.
    // Evaluate at most once per open, even when a seek lands on a keyframe.
    func checkEpisodeTrim(_ item: AVPlayerItem, seconds: Double) -> Bool {
        guard playing, !seeking, !reachedEnd, pendingTarget == nil,
              !transport.failed, !presentation.pickingSource,
              presentation.overlay != .settings, seconds.isFinite, duration > 0,
              item.status == .readyToPlay else { return false }
        if needsIntroCheck {
            needsIntroCheck = false
            let start = trim.start(seconds, duration: duration)
            if start > seconds + 0.5 {
                seek(to: start)
                return true
            }
        }
        if playbackEnd < duration, seconds >= playbackEnd {
            playbackEnded(item)
            return true
        }
        return false
    }
}
