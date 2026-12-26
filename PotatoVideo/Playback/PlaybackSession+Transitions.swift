import AVFoundation
import Combine

extension PlaybackSession {
    func playbackEnded(_ ended: AVPlayerItem) {
        guard transport.consumePlaybackEnd(ended, seeking: seeking) else { return }
        let length = ended.duration.seconds
        if length.isFinite && length > 0 {
            duration = length
            currentTime = length
            services.save(video, episode, length, length, queue.autoplayNext)
            lastSaved = Date()
        } else {
            rememberPosition()
        }
        reachedEnd = true
        showLocalHelp = false
        showSpinner = false
        resetStreamState()
        presentation.keepVisible()

        if sleepMinutes == -1 {
            setSleep(minutes: 0)
            transport.nextBuffer.reset()
            presentation.flash("本集结束，已暂停播放", duration: 2_000_000_000)
            return
        }
        guard !expireSleepIfNeeded(), canAdvance, activeScene, !presentation.pickingSource else {
            transport.nextBuffer.reset()
            return
        }
        // History may still be fetching the list when a nearly finished
        // episode ends. Never carry this intent across a different item.
        pendingAutoplay = ended
        if !queue.episodes.isEmpty || queue.localOnly { playNextIfReady() }
    }

    func playNextIfReady() {
        guard let ended = pendingAutoplay else { return }
        pendingAutoplay = nil
        guard canAdvance, ended === player?.currentItem, let next = queue.autoplayNext,
              activeScene, !presentation.pickingSource, !transport.interrupted,
              !transport.wantsPlayback, !seeking, pendingTarget == nil else { return }
        transition(to: video, choices: alternatives, newEpisode: next, automatic: true)
    }

    func selectEpisode(_ target: Episode) {
        transition(to: video, choices: alternatives, newEpisode: target)
    }

    func switchSource(_ choice: Video, _ choices: [Video]) {
        transition(to: choice, choices: choices, newEpisode: nil)
    }

    // A source change keeps the exact position and pause state. An explicit
    // episode change plays the target's own bookmark. Neither replaces the
    // old player until a new item has loaded and reached the requested time.
    private func transition(to choice: Video, choices: [Video], newEpisode: Episode?, automatic: Bool = false) {
        guard switchTask == nil, !seeking, let oldTime = transport.beginSwitch(fallback: currentTime) else { return }
        pendingAutoplay = nil
        if !reachedEnd { currentTime = oldTime }
        streamRecovery.suspend()
        presentation.beginSwitch(automatic: automatic)
        episodeTarget = newEpisode
        if newEpisode == nil { transport.nextBuffer.reset() }
        rememberPosition()
        switchTask = Task { @MainActor [self] in
            defer {
                presentation.endSwitch()
                transport.finishSwitch()
                episodeTarget = nil
                switchTask = nil
                if sourceError == nil && player != nil { scheduleHide() }
            }
            do {
                try Task.checkCancellation()
                let list: [Episode]
                let next: Episode
                var position: Double
                let url: URL
                if let newEpisode {
                    list = queue.episodes
                    next = newEpisode
                    position = services.offset(choice, next)
                    let cached = services.file(choice, next)
                    if queue.localOnly && cached?.isFileURL != true {
                        sourceError = "本集的本地文件不可用，已保留当前剧集。"
                        return
                    }
                    url = cached ?? next.url
                } else {
                    list = try await services.episodes(choice)
                    try Task.checkCancellation()
                    guard let matched = VideoGroup.matchingEpisode(episode, in: list) else {
                        sourceError = "新片源没有匹配的「\(episode.name)」，已保留原片源和进度。"
                        return
                    }
                    next = matched
                    position = oldTime
                    url = next.url
                }
                let candidate: AVPlayer
                let skip = newEpisode != nil ? trim : EpisodeTrim()
                let warmedStart = max(position, Double(skip.intro))
                if let warmed = transport.nextBuffer.take(videoID: choice.id, episodeID: next.id,
                                                           url: url, position: warmedStart),
                   skip.start(position, duration: warmed.currentItem?.duration.seconds ?? 0) == warmedStart {
                    candidate = warmed
                } else {
                    let loader = SourcePreparation()
                    candidate = try await loader.prepare(url, at: position, trim: skip)
                }
                try Task.checkCancellation()
                guard transport.switching, services.isActive(),
                      await services.canUse(false) else {
                    if !Task.isCancelled { requestDismissal() }
                    return
                }
                try Task.checkCancellation()
                guard !expireSleepIfNeeded() else { return }
                if automatic && (!canAdvance || !activeScene || transport.interrupted) { return }
                let length = candidate.currentItem?.duration.seconds ?? 0
                position = skip.start(position, duration: length)
                reachedEnd = false
                if newEpisode != nil {
                    ignoreOutro = false
                    needsIntroCheck = skip.intro > 0 && (!length.isFinite || length <= 0)
                }
                queue = EpisodeQueue(next, in: list, localOnly: queue.localOnly)
                video = choice
                alternatives = choices
                localURL = url.isFileURL ? url : nil
                resetStreamState()
                duration = length.isFinite && length > 0 ? length : 0
                lastQuality = 0
                currentTime = position
                didPlay = true
                recovery.suspend()
                showSpinner = false
                showLocalHelp = false
                transport.finishSwitch(with: candidate, playNewEpisode: newEpisode != nil)
                services.save(choice, next, position, duration, queue.autoplayNext)
                lastSaved = Date()
            } catch {
                guard !Task.isCancelled else { return }
                if let newEpisode {
                    sourceError = "无法播放「\(newEpisode.name)」，已保留当前剧集和进度。"
                } else if case SourcePreparation.Failure.tooShort = error {
                    sourceError = "新片源短于当前进度，已保留原片源。"
                } else {
                    sourceError = "新片源无法加载或定位到 \(time(oldTime))，已保留原片源和进度。"
                }
            }
        }
    }
}
