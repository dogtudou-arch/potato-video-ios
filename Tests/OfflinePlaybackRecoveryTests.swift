import AVFoundation
import Combine

@main
struct OfflinePlaybackRecoveryTests {
    @MainActor static func main() async {
        testBufferingRules()
        var monitor = OfflinePlaybackRecovery()
        for i in 0..<24 {
            precondition(!monitor.needsHelp(now: Double(i)/2, position: nil, failed: false))
        }
        precondition(monitor.needsHelp(now: 12, position: nil, failed: false))
        _ = monitor.needsHelp(now: 12.5, position: 22, failed: false)
        precondition(!monitor.needsHelp(now: 13, position: 22.5, failed: false))
        monitor.suspend()
        precondition(!monitor.needsHelp(now: 900, position: 22.5, failed: false))
        precondition(monitor.needsHelp(now: 901, position: 22.5, failed: true))

        await exercise(URL(fileURLWithPath: CommandLine.arguments[1]))
        if CommandLine.arguments.count > 2 {
            let stream = URL(string: CommandLine.arguments[2])!
            await exercise(stream)
            let local = URL(fileURLWithPath: CommandLine.arguments[1])
            await switchStreams(local: local, stream: stream)
            await naturalEnd(local, next: stream)
            await naturalEnd(stream, next: local)
            let delayed = stream.deletingLastPathComponent().appendingPathComponent("weak/fixture.m3u8")
            await delayedStream(delayed)
        }
    }

    static func testBufferingRules() {
        func span(_ start: Double, _ length: Double) -> CMTimeRange {
            CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                        duration: CMTime(seconds: length, preferredTimescale: 600))
        }
        let ranges = [span(20, 12), span(0, 5), span(5, 3), span(7, 2)]
        precondition(StreamingBuffer.ahead(at: 2, ranges: ranges) == 7)
        precondition(StreamingBuffer.ahead(at: 10, ranges: ranges) == 0)
        precondition(StreamingBuffer.ahead(at: 21, ranges: ranges) == 11)
        precondition(StreamingBuffer.target(expensive: false, constrained: false) == 90)
        precondition(StreamingBuffer.target(expensive: true, constrained: false) == 30)
        precondition(StreamingBuffer.target(expensive: false, constrained: true) == 15)
        precondition(StreamingBuffer.shouldPreload(duration: 1800, position: 1790, ahead: 10,
                                                  expensive: false, constrained: false))
        precondition(!StreamingBuffer.shouldPreload(duration: 1800, position: 600, ahead: 90,
                                                   expensive: false, constrained: false))
        precondition(!StreamingBuffer.shouldPreload(duration: 1800, position: 1790, ahead: 0.5,
                                                   expensive: false, constrained: false))
        precondition(!StreamingBuffer.shouldPreload(duration: 1800, position: 1790, ahead: 10,
                                                   expensive: false, constrained: true))
        precondition(!StreamingBuffer.shouldPreload(duration: 1800, position: 1760, ahead: 40,
                                                   expensive: true, constrained: false))
        precondition(!StreamingBuffer.shouldPreload(duration: 1800, position: 1800, ahead: 10,
                                                   expensive: false, constrained: false))
        var recovery = StreamRecovery()
        func sample(_ now: Double, _ ahead: Double = 0, failed: Bool = false,
                    position: Double = 79.25, canResume: Bool = true) -> StreamRecovery.Action {
            recovery.sample(now: now, position: position, ahead: ahead, failed: failed,
                            waiting: true, canResume: canResume)
        }
        precondition(sample(0) == .wait && sample(2, 4) == .wait)
        precondition(sample(3, 5) == .resume && sample(4, 6) == .wait)
        precondition(sample(19, 9) == .wait && sample(36, 12) == .wait)
        recovery.suspend()
        precondition(sample(90) == .wait && sample(103, 2) == .wait)
        precondition(sample(120) == .wait && sample(121) == .reconnect)
        precondition(sample(122) == .wait && sample(141) == .offerRetry)
        precondition(sample(142, position: 100) == .wait)
        precondition(sample(143, failed: true, position: 100) == .wait)
        precondition(sample(145, failed: true, position: 100) == .reconnect)
        recovery = StreamRecovery()
        precondition(sample(0, 6) == .wait && sample(5, 6, canResume: false) == .wait)
        precondition(sample(19, 6, canResume: false) == .offerRetry)
        precondition(sample(20, 6) == .resume)
        precondition(sample(21, 6) == .wait && sample(38, 6) == .offerRetry)
        var frozen = StreamRecovery()
        func onReturn(_ now: Double, at position: Double = 120) -> StreamRecovery.Action {
            frozen.sample(now: now, position: position, ahead: 90, failed: false,
                          waiting: false, canResume: true)
        }
        precondition(onReturn(0) == .wait && onReturn(3) == .wait)
        precondition(onReturn(4) == .resume && onReturn(5) == .wait)
        precondition(onReturn(10) == .offerRetry && onReturn(11, at: 121) == .wait)
        print("Buffer ranges, frozen clock, network policy and bounded reconnect passed")
    }

    @MainActor static func delayedStream(_ url: URL) async {
        let transport = PlaybackTransport()
        transport.open(url, at: 0)
        defer { transport.close() }
        let player = transport.player!
        let item = player.currentItem!
        precondition(player.automaticallyWaitsToMinimizeStalling)
        precondition(item.preferredForwardBufferDuration >= 15)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        item.add(output)
        var peak = 0.0
        var frames = 0
        var recovery = StreamRecovery()
        for _ in 0..<180 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            precondition(!transport.failed && item === player.currentItem)
            let time = player.currentTime()
            guard time.seconds.isFinite else { continue }
            StreamingBuffer.tune(item)
            let ahead = StreamingBuffer.ahead(item, at: time.seconds)
            peak = max(peak, ahead)
            let action = recovery.sample(now: ProcessInfo.processInfo.systemUptime, position: time.seconds,
                ahead: ahead, failed: false, waiting: player.timeControlStatus != .playing,
                canResume: item.status == .readyToPlay)
            if action == .resume { player.playImmediately(atRate: 1) }
            precondition(action != .reconnect && action != .offerRetry)
            if time.seconds >= 5, output.hasNewPixelBuffer(forItemTime: time),
               output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) != nil { frames += 1 }
            if frames >= 3 && peak >= 4 {
                print("Weak stream passed: peak buffered \(peak)s, frames after delayed segment \(frames)")
                return
            }
        }
        fatalError("Delayed HLS did not progress: \(peak) buffered, \(frames) frames after delay")
    }

    @MainActor static func naturalEnd(_ first: URL, next: URL) async {
        let transport = PlaybackTransport()
        transport.open(first, at: 0)
        let item = transport.player!.currentItem!
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        item.add(output)
        let other = AVPlayerItem(url: first)
        precondition(!transport.consumePlaybackEnd(other, seeking: false))
        precondition(!transport.consumePlaybackEnd(item, seeking: true))
        transport.pause()
        precondition(!transport.consumePlaybackEnd(item, seeking: false))
        transport.play()
        transport.beginInterruption()
        precondition(!transport.consumePlaybackEnd(item, seeking: false))
        transport.endInterruption(shouldResume: true)
        // Drive a genuine AVPlayer end-of-playback notification instead of
        // faking completion by calling the handler at an arbitrary time.
        item.forwardPlaybackEndTime = CMTime(seconds: 2, preferredTimescale: 600)
        var accepted = false
        let observer = NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            .receive(on: RunLoop.main)
            .sink { note in
                guard let ended = note.object as? AVPlayerItem else { return }
                if transport.consumePlaybackEnd(ended, seeking: false) { accepted = true }
            }
        defer { observer.cancel() }
        for _ in 0..<150 {
            if accepted { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        precondition(accepted && !transport.playing, "Natural end notification was not accepted")
        precondition(!transport.consumePlaybackEnd(item, seeking: false))
        precondition(transport.beginSwitch() != nil)
        do {
            let fresh = try await SourcePreparation().prepare(next, at: 0)
            transport.finishSwitch(with: fresh, playNewEpisode: true)
            precondition(!transport.consumePlaybackEnd(item, seeking: false))
            await requireMovement(transport, near: 0)
            transport.close()
            print("Autoplay natural end passed: \(first.pathExtension) to \(next.pathExtension)")
        } catch { fatalError("Autoplay failed: \(error)") }
    }

    @MainActor static func requireWarmPlayer(_ buffer: NextEpisodeBuffer) async -> AVPlayer {
        for _ in 0..<120 {
            if let player = buffer.player, player.status == .readyToPlay, let item = player.currentItem {
                precondition(player.isMuted && player.rate == 0 && item.status == .readyToPlay)
                // A headless renderer can report an empty range even after preroll.
                // The frame check after handoff is the test for usable media.
                let ahead = StreamingBuffer.ahead(item, at: player.currentTime().seconds)
                print("Next episode preroll ready: \(ahead)s buffered before handoff")
                return player
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        fatalError("The loopback HLS episode did not finish preroll")
    }

    @MainActor static func switchStreams(local: URL, stream: URL) async {
        let transport = PlaybackTransport()
        transport.open(local, at: 7)
        await requireMovement(transport, near: 7)
        let original = transport.player!
        original.volume = 0.45
        let first = transport.beginSwitch()!
        precondition(original.rate == 0 && !transport.playing && first > 6)
        do {
            let candidate = try await SourcePreparation().prepare(stream, at: first)
            precondition(abs(candidate.currentTime().seconds - first) < 1)
            precondition(candidate.currentItem!.preferredForwardBufferDuration >= 15)
            transport.finishSwitch(with: candidate)
            precondition(transport.player === candidate && original.currentItem == nil)
            precondition(abs(candidate.volume - 0.45) < 0.01)
            await requireMovement(transport, near: first)

            transport.pause()
            let pausedAt = transport.beginSwitch()!
            let back = try await SourcePreparation().prepare(local, at: pausedAt)
            precondition(back.currentItem!.preferredForwardBufferDuration == 0)
            transport.finishSwitch(with: back)
            try await Task.sleep(nanoseconds: 250_000_000)
            precondition(back.rate == 0 && !transport.playing)
            precondition(abs(back.currentTime().seconds - pausedAt) < 1)
            _ = transport.beginSwitch()
            do {
                _ = try await SourcePreparation().prepare(stream, at: 600)
                fatalError("A stream shorter than the bookmark must not replace playback")
            } catch SourcePreparation.Failure.tooShort {}
            transport.finishSwitch()
            precondition(transport.player === back && back.rate == 0)
            transport.play()
            await requireMovement(transport, near: pausedAt)

            let rollbackAt = transport.beginSwitch()!
            do {
                _ = try await SourcePreparation().prepare(local.appendingPathExtension("missing"), at: rollbackAt)
                fatalError("Missing item must fail")
            } catch SourcePreparation.Failure.unavailable {}
            transport.finishSwitch()
            precondition(transport.player === back)

            let buffer = transport.nextBuffer
            buffer.warm(videoID: "show", episodeID: "cancelled", url: stream, position: 0)
            buffer.reset()
            precondition(buffer.player == nil)
            buffer.warm(videoID: "show", episodeID: "02", url: stream, position: 2)
            await requireMovement(transport, near: rollbackAt)
            let stale = await requireWarmPlayer(buffer)
            precondition(stale !== back && transport.player === back && transport.playing)
            precondition(buffer.take(videoID: "show", episodeID: "03", url: stream, position: 2) == nil)
            precondition(buffer.player == nil && stale.currentItem == nil)

            let activeTime = back.currentTime().seconds
            buffer.warm(videoID: "show", episodeID: "02", url: stream, position: 0)
            await requireMovement(transport, near: activeTime)
            let ready = await requireWarmPlayer(buffer)
            precondition(ready !== stale && transport.player === back && back.currentTime().seconds > activeTime)

            // A natural end preserves the candidate, unlike an explicit user pause.
            precondition(transport.consumePlaybackEnd(back.currentItem!, seeking: false))
            precondition(!transport.playing && buffer.player === ready)
            precondition(transport.beginSwitch() != nil)
            guard let fresh = buffer.take(videoID: "show", episodeID: "02", url: stream, position: 0) else {
                fatalError("The requested next episode was not retained")
            }
            precondition(fresh === ready && buffer.player == nil)
            precondition(fresh.currentItem!.preferredForwardBufferDuration >= 15)
            transport.finishSwitch(with: fresh, playNewEpisode: true)
            precondition(transport.playing && transport.player === ready && back.currentItem == nil)
            precondition(!fresh.isMuted && abs(fresh.volume - 0.45) < 0.01)
            buffer.reset()
            await requireMovement(transport, near: 0)
            print("Next episode preloading, mismatch rejection and same-player handoff passed")
            _ = transport.beginSwitch()
            let returning = try await SourcePreparation().prepare(local, at: rollbackAt)
            transport.finishSwitch(with: returning, playNewEpisode: true)
            buffer.warm(videoID: "show", episodeID: "02", url: stream, position: 0)
            await requireMovement(transport, near: rollbackAt)
            let discarded = await requireWarmPlayer(buffer)
            transport.pause()
            precondition(buffer.player == nil && discarded.currentItem == nil && transport.player === returning)
            precondition(buffer.take(videoID: "show", episodeID: "02", url: stream, position: 0) == nil)
            print("AVPlayer next and previous episode playback passed")
            transport.close()
            print("AVPlayer source switch / pause / rollback passed")
        } catch { fatalError("Switch error: \(error)") }
    }

    @MainActor static func exercise(_ url: URL) async {
        let transport = PlaybackTransport()
        transport.open(url, at: 10)
        let initial = transport.player!
        await requireMovement(transport, near: 10)
        transport.seek(to: 3)
        transport.seek(to: 5)
        transport.seek(to: 18)
        await requireMovement(transport, near: 18)
        precondition(transport.player === initial)
        transport.seek(to: 6)
        transport.pause()
        try? await Task.sleep(nanoseconds: 650_000_000)
        precondition(!transport.playing && initial.rate == 0)
        transport.play()
        await requireMovement(transport, near: 6)
        // Reproduce a missing end notification after returning to the app,
        // then exercise the same explicit play request on MP4 and HLS.
        let before = initial.currentTime().seconds
        let bufferedItem = initial.currentItem
        transport.setActive(false)
        transport.beginInterruption()
        transport.setActive(true)
        precondition(transport.interrupted && !transport.playing && initial.rate == 0)
        transport.play()
        transport.endInterruption(shouldResume: false)
        await requireMovement(transport, near: before)
        precondition(transport.player === initial && initial.currentItem === bufferedItem)
        print("AVPlayer \(url.pathExtension) resumed frames after interruption without replacing item")
        transport.beginInterruption()
        transport.pause()
        transport.endInterruption(shouldResume: true)
        precondition(!transport.playing && initial.rate == 0)
        transport.seek(to: 14)
        transport.open(url, at: 0)
        await requireMovement(transport, near: 0)
        transport.close()
        precondition(transport.player == nil && transport.pendingTarget == nil)
        print("AVPlayer \(url.pathExtension) resume / rapid seeks / pause / restart passed")
    }

    @MainActor static func requireMovement(_ transport: PlaybackTransport, near target: Double) async {
        let player = transport.player!
        // This is a silent test file. A command-line app has no on-screen
        // AVPlayerLayer to consume frames, so attach a real video output.
        let item = player.currentItem!
        // The CLI has no display layer. Keep rendering into the same sink
        // during the handoff and every subsequent pause, seek or rollback.
        let output: AVPlayerItemVideoOutput
        if let current = item.outputs.first as? AVPlayerItemVideoOutput {
            output = current
        } else {
            output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
            item.add(output)
        }
        var first: Double?
        var frames = 0
        for _ in 0..<150 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if transport.failed { fatalError("Player error: \(String(describing: player.currentItem?.error))") }
            let time = player.currentTime()
            if output.hasNewPixelBuffer(forItemTime: time),
               output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) != nil { frames += 1 }
            guard transport.pendingTarget == nil, player.timeControlStatus == .playing else { continue }
            let position = time.seconds
            if first == nil {
                precondition(abs(position - target) < 2.5, "Wrong target \(position), expected \(target)")
                first = position
            }
            if let first, position > first + 0.65 && frames > 1 { return }
        }
        fatalError("No progress near \(target): time \(player.currentTime().seconds), status \(player.timeControlStatus.rawValue), item \(item.status.rawValue), reason \(player.reasonForWaitingToPlay?.rawValue ?? "-"), frames \(frames), rate \(player.rate)")
    }
}
