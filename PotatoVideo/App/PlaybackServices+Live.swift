import AVFoundation

extension PlaybackServices {
    static func live(for download: SavedEpisode?) -> PlaybackServices {
        let folder = download.map { DownloadGroup.playbackRows(for: $0, in: OfflineLibrary.shared.items) }
        func localRow(_ video: Video, _ episode: Episode) -> SavedEpisode? {
            guard video.id == download?.video.id else { return nil }
            return folder?.first { $0.episode == episode }
        }
        return PlaybackServices(
            isActive: { UsageWindow.isActive() },
            previouslyEnabled: { UserDefaults.standard.object(forKey: "management_disabled") as? Bool == false },
            canUse: { await DeviceManagement.shared.canUse(force: $0) },
            openAudio: { try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback) },
            activateAudio: {
                do {
                    try AVAudioSession.sharedInstance().setActive(true)
                    return true
                } catch { return false }
            },
            episodes: { try await VideoAPI.episodes(for: $0) },
            localEpisodes: { video in
                if let folder, video.id == download?.video.id {
                    return folder.compactMap { $0.file?.isFileURL == true ? $0.episode : nil }
                }
                return OfflineLibrary.shared.items.reversed().compactMap { row in
                    guard row.video.id == video.id, row.file?.isFileURL == true else { return nil }
                    return row.episode
                }
            },
            file: { video, episode in
                if video.id == download?.video.id { return localRow(video, episode)?.file }
                return OfflineLibrary.shared.file(for: video, episode)
            },
            fileUnavailable: { OfflineLibrary.shared.fileError = "本机文件已失效，未切换到在线播放。" },
            offset: { LocalLibrary.shared.offset($0, $1) },
            save: { video, episode, time, duration, next in
                let origin = localRow(video, episode)?.video ?? video
                // One offline folder may include downloads from several
                // providers. Do not bind the next source URL to the wrong video.
                let upcoming = next.flatMap { value -> Episode? in
                    if let row = localRow(video, value), row.video.id != origin.id { return nil }
                    return value
                }
                LocalLibrary.shared.save(origin, episode, time, duration, next: upcoming)
            },
            recordQuality: { UserDefaults.standard.set("\($1)P", forKey: "quality_" + $0.id) }
        )
    }
}
