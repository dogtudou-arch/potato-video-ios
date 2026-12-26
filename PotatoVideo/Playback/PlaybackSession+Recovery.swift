import AVFoundation
import Combine

extension PlaybackSession {
    func resetStreamState() {
        streamRecovery = StreamRecovery()
        showStreamHelp = false
        reconnecting = false
        bufferedUntil = 0
    }

    func retryStream(manual: Bool) {
        guard localURL == nil, !queue.localOnly, !transport.switching,
              !episode.url.isFileURL, activeScene, manual || playing else { return }
        if manual {
            guard activateAudio() else { return }
            resetStreamState()
        }
        let position = pendingTarget ?? currentTime
        guard position.isFinite, position >= 0 else { return }
        if didPlay { services.save(video, episode, position, duration, queue.autoplayNext) }
        didPlay = false
        currentTime = position
        bufferedUntil = 0
        showStreamHelp = false
        reconnecting = true
        showSpinner = true
        transport.open(episode.url, at: position)
        scheduleHide()
    }

    func checkStream(_ player: AVPlayer) {
        guard let item = player.currentItem, !queue.localOnly else { return }
        StreamingBuffer.tune(item)
        let position = pendingTarget ?? currentTime
        let bufferedAhead = StreamingBuffer.ahead(item, at: position)
        if !seeking { bufferedUntil = position + bufferedAhead }
        guard playing, !seeking, !presentation.pickingSource, activeScene else {
            streamRecovery.suspend()
            return
        }
        let running = player.timeControlStatus == .playing && pendingTarget == nil && !transport.failed
        if running {
            reconnecting = false
            showStreamHelp = false
            prepareNextIfNeeded(position: position, ahead: bufferedAhead)
        } else if player.timeControlStatus == .waitingToPlayAtSpecifiedRate || transport.failed {
            transport.nextBuffer.reset()
        }
        let action = streamRecovery.sample(now: ProcessInfo.processInfo.systemUptime, position: position,
            ahead: bufferedAhead, failed: transport.failed, waiting: !running,
            canResume: pendingTarget == nil && item.status == .readyToPlay)
        switch action {
        case .wait: break
        case .resume: player.playImmediately(atRate: playbackSpeed)
        case .reconnect: retryStream(manual: false)
        case .offerRetry:
            showStreamHelp = true
            reconnecting = false
            presentation.keepVisible()
        }
    }

    func prepareNextIfNeeded(position: Double, ahead: Double) {
        let buffer = transport.nextBuffer
        guard canAdvance else { buffer.reset(); return }
        let end = playbackEnd
        if buffer.attempted {
            // Avoid repeatedly starting and cancelling around the start threshold.
            if !StreamingBuffer.permitsPreload || (ahead < 5 && end - position > ahead + 1) {
                buffer.reset()
            }
            return
        }
        guard StreamingBuffer.canPreload(duration: end, position: position, ahead: ahead),
              let next = queue.autoplayNext, !next.url.isFileURL,
              services.file(video, next) == nil else { return }
        buffer.warm(videoID: video.id, episodeID: next.id, url: next.url,
                    position: max(Double(introSeconds), services.offset(video, next)))
    }

    func retryLocal(at position: Double) {
        guard let localURL, activateAudio() else { return }
        let target = duration > 0 ? min(position, max(0, duration - 1)) : position
        showLocalHelp = false
        recovery.suspend()
        currentTime = target
        didPlay = false
        transport.open(localURL, at: target)
        scheduleHide()
    }

    func checkLocalPlayback(seconds: Double) {
        guard playing, !seeking, activeScene else {
            recovery.suspend()
            return
        }
        showLocalHelp = recovery.needsHelp(now: ProcessInfo.processInfo.systemUptime,
                                           position: pendingTarget == nil ? seconds : nil,
                                           failed: transport.failed)
    }
}
