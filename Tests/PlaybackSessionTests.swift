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
        let services = PlaybackServices(
            isActive: { true }, previouslyEnabled: { false }, canUse: { _ in allowed },
            openAudio: { opened += 1 }, activateAudio: { audioAvailable }, episodes: { _ in
                playlistRequests += 1
                return [first, second]
            }, localEpisodes: { _ in [first, second] },
            file: { _, _ in nil }, fileUnavailable: { missing = true },
            offset: { _, _ in 0 }, save: { _, _, _, _ in }, recordQuality: { _, _ in })
        @MainActor func make() -> PlaybackSession {
            PlaybackSession(video: video, queue: EpisodeQueue(first, in: [], localOnly: true),
                            alternatives: [], services: services)
        }

        let remote = Episode(name: "第1集", url: URL(string: "https://example.invalid/movie.m3u8")!)
        let online = PlaybackSession(video: video, queue: EpisodeQueue(remote, in: [remote]),
                                     alternatives: [], services: services)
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
        print("Foreground resume passed: user pause, suspension, missing or late interruption end and buffered retry")
    }
}
