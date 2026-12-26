import AVFoundation
import Foundation

@main struct PlaybackSessionTests {
    @MainActor static func main() async {
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let video = Video(source: Source.all[0], vodID: "demo", title: "测试", year: "",
                          remarks: "", version: "")
        let first = Episode(name: "第1集", url: url)
        let second = Episode(name: "第2集", url: url)
        var allowed = true
        var missing = false
        var playlistRequests = 0
        var opened = 0
        var audioAvailable = true
        var lastSaved: (Double, Episode?)?
        let suite = "potato.session.tests." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        let services = PlaybackServices(
            isActive: { true }, previouslyEnabled: { false }, canUse: { _ in allowed },
            openAudio: { opened += 1 }, activateAudio: { audioAvailable }, episodes: { _ in
                playlistRequests += 1
                return [first, second]
            }, localEpisodes: { _ in [first, second] },
            file: { _, _ in nil }, fileUnavailable: { missing = true },
            offset: { _, _ in 0 }, save: { _, _, seconds, _, next in lastSaved = (seconds, next) }, recordQuality: { _, _ in })
        @MainActor func make() -> PlaybackSession {
            PlaybackSession(video: video, queue: EpisodeQueue(first, in: [], localOnly: true),
                            alternatives: [], services: services, preferences: prefs)
        }

        let remote = Episode(name: "第1集", url: URL(string: "https://example.invalid/movie.m3u8")!)
        let online = PlaybackSession(video: video, queue: EpisodeQueue(remote, in: [remote]),
                                     alternatives: [], services: services, preferences: prefs)
        online.duration = 60
        online.currentTime = 20.25
        online.bufferedUntil = 32.9
        precondition(online.bufferCaption == "缓冲 12 秒")
        online.seeking = true
        precondition(online.bufferCaption == "缓冲 – 秒")
        online.seeking = false
        online.currentTime = 56.5
        precondition(online.bufferCaption == "缓冲 0 秒")
        online.bufferedUntil = 90
        precondition(online.bufferCaption == "缓冲 3 秒")
        online.localURL = url
        precondition(online.bufferCaption == nil && make().bufferCaption == nil)
        print("Player buffer caption passed: online, seek, media end and offline")

        let invalid = make()
        await invalid.start()
        precondition(missing && invalid.shouldDismiss && opened == 0)

        allowed = false
        let disabled = make()
        await disabled.start(download: url)
        precondition(disabled.shouldDismiss && disabled.player == nil && opened == 0)

        allowed = true
        let session = make()
        await session.start(download: url)
        precondition(session.localURL == url && session.queue.autoplayNext == second)
        precondition(session.playing && opened == 1)
        let original = session.player
        let ui = session.presentation
        ui.toggle(playing: true)
        precondition(!ui.controlsVisible && session.playing)
        session.togglePlayback()
        precondition(!session.playing && ui.controlsVisible)
        session.togglePlayback()
        precondition(session.playing && session.player === original)
        ui.present(.episodes(.favorite))
        let earlier = ui.overlayID
        session.togglePlayback()
        precondition(session.playing && ui.panel == .favorite)
        ui.close()
        ui.present(.episodes(.download))
        precondition(ui.overlayID != earlier && ui.panel == .download && !ui.pickingSource)
        ui.close()

        // A missing offline neighbour must roll back without a playlist request.
        session.selectEpisode(second)
        await session.switchTask?.value
        precondition(session.sourceError != nil && session.player === original)
        precondition(session.episode == first && playlistRequests == 0 && session.playing)
        session.setActive(false)
        session.stop()
        session.tick()
        precondition(session.player == nil && !session.playing && ui.overlay == nil)
        print("Session lifecycle, controls, panel ownership, device status and offline rollback passed")

        // Drive the online controls with a local fixture so the test never contacts a provider.
        online.localURL = nil
        online.transport.open(url, at: 0)
        let player = online.player!
        let item = player.currentItem!
        online.duration = 200
        online.currentTime = 10
        online.bufferedUntil = 100
        precondition(online.bufferCaption == "缓冲 90 秒")
        online.setActive(false)
        player.pause()
        online.setActive(true)
        precondition(online.playing && online.player === player)
        online.beginInterruption(wasSuspended: true)
        precondition(online.playing && online.player === player)
        online.togglePlayback()
        online.setActive(false)
        online.setActive(true)
        online.beginInterruption(wasSuspended: true)
        precondition(!online.playing && online.player === player)
        online.togglePlayback()
        precondition(online.playing)

        // A real interruption may have no matching end. The first tap can fail
        // while another app owns audio. A later tap must reuse the buffered item.
        audioAvailable = false
        online.beginInterruption()
        player.pause()
        online.setActive(false)
        online.setActive(true)
        online.togglePlayback()
        precondition(!online.playing && online.player === player)
        audioAvailable = true
        online.togglePlayback()
        precondition(online.playing && online.player === player)
        online.endInterruption(shouldResume: false)
        precondition(online.playing && player.currentItem === item && online.bufferCaption == "缓冲 90 秒")

        online.beginInterruption()
        online.endInterruption(shouldResume: false)
        online.setActive(false)
        online.setActive(true)
        precondition(!online.playing)
        online.togglePlayback()
        online.beginInterruption()
        player.pause()
        online.setActive(false)
        online.endInterruption(shouldResume: true)
        precondition(player.rate == 0)
        online.setActive(true)
        precondition(online.playing && online.player === player && player.currentItem === item)
        online.stop()

        let demo = make()
        precondition(demo.introSeconds == 0 && demo.playbackSpeed == 1 && demo.canAdvance)
        demo.setSkip(intro: 3, outro: 4)
        demo.setSpeed(1.75)
        demo.autoplayEnabled = false
        let prefsCheck = make()
        precondition(prefsCheck.trim == EpisodeTrim(intro: 3, outro: 4))
        precondition(prefsCheck.playbackSpeed == 1.75 && !prefsCheck.canAdvance)
        let other = Video(source: Source.all[0], vodID: "other", title: "其他剧", year: "",
                          remarks: "", version: "")
        let otherSession = PlaybackSession(video: other, queue: demo.queue, alternatives: [],
                                           services: services, preferences: prefs)
        precondition(otherSession.trim == EpisodeTrim())
        precondition(demo.trim.start(0, duration: 30) == 3 && demo.trim.start(10, duration: 30) == 10)
        precondition(demo.trim.end(30) == 26 && demo.trim.end(6) == 6)
        precondition(demo.trim.start(0, duration: 6) == 0)
        demo.setSpeed(9)
        precondition(demo.playbackSpeed == 1.75)
        await demo.start(download: url)
        for _ in 0..<200 {
            if demo.pendingTarget == nil { break }
            try? await Task.sleep(nanoseconds: 30_000_000)
        }
        guard let fixture = demo.player, let playingItem = fixture.currentItem else {
            preconditionFailure("Missing playback fixture")
        }
        precondition(demo.pendingTarget == nil && fixture.currentTime().seconds >= 2.5)
        demo.tick()
        precondition(demo.playbackEnd == 26)
        demo.togglePlayback()
        demo.setSpeed(0.5)
        precondition(!demo.playing && fixture.rate == 0)
        demo.togglePlayback()
        demo.setActive(false)
        demo.setActive(true)
        precondition(demo.playing && fixture.rate == 0.5)
        demo.autoplayEnabled = true
        demo.setSleep(minutes: -1)
        precondition(!demo.canAdvance)
        precondition(demo.checkEpisodeTrim(playingItem, seconds: 26.25))
        demo.rememberPosition()
        precondition(demo.switchTask == nil && !demo.playing && demo.sleepMinutes == 0)
        precondition(lastSaved?.0 == 30 && lastSaved?.1 == second)
        demo.seek(to: 27)
        precondition(!demo.reachedEnd && demo.playbackEnd == 30)
        demo.stop()

        let timer = make()
        timer.setSkip(intro: 0, outro: 0)
        await timer.start(download: url)
        let now = Date()
        timer.setSleep(minutes: 15, now: now)
        precondition(!timer.expireSleepIfNeeded(now: now.addingTimeInterval(899)))
        precondition(timer.expireSleepIfNeeded(now: now.addingTimeInterval(900)))
        precondition(!timer.playing && timer.sleepDeadline == nil)
        timer.togglePlayback()
        timer.autoplayEnabled = false
        timer.playbackEnded(timer.player!.currentItem!)
        precondition(timer.switchTask == nil && !timer.playing)
        timer.stop()
        print("Player options passed: scope, intro, end timer, replay, speed, timed pause and disabled autoplay")

        let third = Episode(name: "第3集", url: url)
        let jump = PlaybackSession(video: video, queue: EpisodeQueue(first, in: [first, second, third]),
                                   alternatives: [], services: services, preferences: prefs)
        jump.setSpeed(1.25)
        jump.setSkip(intro: 2, outro: 1)
        jump.transport.open(url, at: 0)
        jump.presentation.present(.playlist)
        jump.togglePlayback()
        precondition(jump.playing)
        jump.presentation.close()
        jump.selectEpisode(third)
        await jump.switchTask?.value
        precondition(jump.episode == third && jump.currentTime == 2 && jump.transport.player?.rate == 1.25)
        jump.stop()
        print("Jump to arbitrary episode passed: trim and speed preserved")
        print("Foreground resume passed: user pause, suspension, missing or late interruption end and buffered retry")
    }
}
