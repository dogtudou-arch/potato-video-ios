import AVFoundation
import Combine

extension PlaybackSession {
    func scheduleHide() {
        presentation.scheduleHide(playing: playing && !seeking)
    }

    func presentSources() {
        pendingAutoplay = nil
        presentation.present(.sources)
    }

    func setScrubbing(_ editing: Bool) {
        seeking = editing
        if editing {
            presentation.keepVisible()
            transport.nextBuffer.reset()
        } else {
            seek(to: currentTime)
            scheduleHide()
        }
    }

    func seekBy(_ seconds: Double) {
        guard let player else { return }
        let limit = duration > 0 ? duration : Double.greatestFiniteMagnitude
        let target = min(limit, max(0, (pendingTarget ?? player.currentTime().seconds) + seconds))
        guard target.isFinite else { return }
        presentation.flash(seconds > 0 ? "+15s" : "−15s")
        seek(to: target)
    }

    func seek(to target: Double) {
        pendingAutoplay = nil
        guard target.isFinite else { return }
        reachedEnd = false
        needsIntroCheck = false
        ignoreOutro = duration > 0 && target >= trim.end(duration)
        if localURL != nil && (showLocalHelp || transport.failed) {
            retryLocal(at: target)
            return
        }
        recovery.suspend()
        resetStreamState()
        currentTime = target
        transport.seek(to: target)
    }

    func togglePlayback() {
        guard activeScene, player != nil, !transport.switching, !seeking,
              presentation.overlay == nil else { return }
        pendingAutoplay = nil
        if localURL == nil && (showStreamHelp || transport.failed) {
            retryStream(manual: true)
        } else if showLocalHelp || (localURL != nil && transport.failed) {
            retryLocal(at: currentTime)
        } else if playing {
            streamRecovery.suspend()
            transport.pause()
            showSpinner = false
            presentation.keepVisible()
            return
        } else {
            // iOS may never send an interruption-ended event. An explicit
            // play request can reclaim audio and clear the stale flag in play().
            guard activateAudio() else { return }
            recovery.suspend()
            streamRecovery.suspend()
            if reachedEnd || (duration > 0 && currentTime >= duration - 0.15) {
                seek(to: trim.start(0, duration: duration))
            }
            transport.play()
        }
        scheduleHide()
    }

    // bufferedUntil is the end of the continuous loaded range at the
    // playhead. It does not include disconnected ranges or the next episode.
    var bufferCaption: String? {
        guard !queue.localOnly, localURL == nil, !episode.url.isFileURL else { return nil }
        guard !seeking, pendingTarget == nil, !transport.switching,
              currentTime.isFinite, currentTime >= 0, bufferedUntil.isFinite else { return "缓冲 – 秒" }
        let end = duration.isFinite && duration > 0 ? min(duration, bufferedUntil) : bufferedUntil
        let seconds = Int(exactly: max(0, end - currentTime).rounded(.down)) ?? 0
        return "缓冲 \(seconds) 秒"
    }

    func time(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00" }
        let value = Int(seconds)
        if value >= 3600 {
            return String(format: "%02d:%02d:%02d", value / 3600, value / 60 % 60, value % 60)
        }
        return String(format: "%02d:%02d", value / 60, value % 60)
    }
}
