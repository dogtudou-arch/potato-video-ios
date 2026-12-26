import AVFoundation

extension PlaybackServices {
    static var live: PlaybackServices {
        PlaybackServices(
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
                OfflineLibrary.shared.items.reversed().compactMap { row in
                    guard row.video.id == video.id, row.file?.isFileURL == true else { return nil }
                    return row.episode
                }
            },
            file: { OfflineLibrary.shared.file(for: $0, $1) },
            fileUnavailable: { OfflineLibrary.shared.fileError = "本机文件已失效，未切换到在线播放。" },
            offset: { LocalLibrary.shared.offset($0, $1) },
            save: { LocalLibrary.shared.save($0, $1, $2, $3) },
            recordQuality: { UserDefaults.standard.set("\($1)P", forKey: "quality_" + $0.id) }
        )
    }
}
