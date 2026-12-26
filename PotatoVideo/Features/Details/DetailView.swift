import SwiftUI

struct DetailView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: VideoStore
    @EnvironmentObject private var favorites: FavoritesStore
    @StateObject private var model: DetailViewModel
    @State private var selectedEpisode: Episode?
    @State private var pickingDownloads = false
    let returnTitle: String
    private let folderID: UUID?

    init(video: Video, alternatives: [Video] = [], returnTitle: String = "返回搜索结果", folderID: UUID? = nil) {
        _model = StateObject(wrappedValue: DetailViewModel(video: video, alternatives: alternatives) {
            try await VideoAPI.episodes(for: $0)
        })
        self.returnTitle = returnTitle
        self.folderID = folderID
    }

    private var video: Video { model.video }
    private var episodes: [Episode] { model.episodes }
    private var options: [Video] { model.options(in: store.results) }
    private let columns = [GridItem(.adaptive(minimum: 54, maximum: 54), spacing: 27)]

    // Resolve the saved labels against the active source, including after a switch.
    private func markedIndices(for keys: Set<String>) -> [Int] {
        var remaining = keys
        return episodes.indices.filter { remaining.remove(VideoGroup.bookmarkKey(episodes[$0])) != nil }
    }

    @ViewBuilder private var markedEpisodes: some View {
        if let folderID, let folder = favorites.folders.first(where: { $0.id == folderID }) {
            let keys = folder.markedEpisodeKeys(for: video)
            if !keys.isEmpty {
                let indices = markedIndices(for: keys)
                VStack(alignment: .leading, spacing: 10) {
                    Label("已收藏的剧集（\(keys.count)）", systemImage: "star.fill")
                        .font(.headline).foregroundStyle(MailStyle.green)
                    if !indices.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 10) {
                                ForEach(indices, id: \.self) { index in
                                    let episode = episodes[index]
                                    let title = episode.name.isEmpty ? "第\(index + 1)集" : episode.name
                                    Button { selectedEpisode = episode } label: {
                                        Label(title, systemImage: "play.fill")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(MailStyle.green)
                                            .padding(.horizontal, 14).frame(minHeight: 44)
                                            .background(.white.opacity(0.88), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("播放" + title)
                                }
                            }
                        }
                    }
                    if indices.count < keys.count {
                        Text("有 \(keys.count - indices.count) 集在当前片源中找不到，可尝试切换片源。")
                            .font(.subheadline).foregroundStyle(Theme.muted)
                    }
                }
            }
        }
    }

    var body: some View {
        ZStack {
            FrostedBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 12) {
                        BackArrow(label: returnTitle) { dismiss() }
                        Text(video.title).font(.title2.bold()).foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.leading)
                    }
                    HStack(spacing: 8) {
                        Text(video.details).font(.system(size: 14)).foregroundStyle(Theme.muted)
                        Spacer(minLength: 0)
                        SourceButton(video: video, options: options, discover: true) { selected, choices in
                            model.select(selected, choices: choices)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 4)
                    .background(.white.opacity(0.8), in: RoundedRectangle(cornerRadius: 15))
                    if case let .failed(message) = model.phase {
                        Text(message).font(.subheadline).foregroundStyle(Theme.ink)
                    }
                    SaveVideoButton(video: video)
                    if model.phase == .loading {
                        ProgressView().tint(Theme.teal)
                    } else if !episodes.isEmpty {
                        markedEpisodes
                        Button { pickingDownloads = true } label: {
                            Label("下载选集", systemImage: "arrow.down.to.line").font(.headline)
                                .foregroundStyle(MailStyle.green).padding(12).background(.white.opacity(0.82), in: Capsule())
                        }
                        Text("选择剧集（\(episodes.count)）")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(Theme.ink)
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 27) {
                            ForEach(episodes.indices, id: \.self) { index in
                                let episode = episodes[index]
                                Button { selectedEpisode = episode } label: {
                                    Text(String(format: "%02d", index + 1))
                                        .font(.system(size: 17, weight: .bold))
                                        .foregroundStyle(Theme.ink)
                                        .frame(width: 54, height: 54)
                                        .background(.white.opacity(0.74), in: RoundedRectangle(cornerRadius: 9))
                                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(.white.opacity(0.7)))
                                }
                                .accessibilityLabel(episode.name)
                            }
                        }
                    }
                }
                .padding(18)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $pickingDownloads) { DownloadPicker(video: video, episodes: episodes) }
        .fullScreenCover(item: $selectedEpisode) { episode in
            PlayerScreen(video: video, episode: episode, episodes: episodes, alternatives: options) { choice, available, all in
                model.applyPlaybackSource(choice, episodes: available, choices: all)
            }
        }
        .task(id: model.requestID) {
            await model.load { source in
                store.rememberSource(source, in: VideoGroup.containing(source, in: options))
            }
        }
    }
}
