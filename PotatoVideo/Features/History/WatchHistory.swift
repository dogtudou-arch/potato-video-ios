import SwiftUI

struct WatchHistory: View {
    @ObservedObject private var library = LocalLibrary.shared
    @State private var clear = false
    @State private var playing: Watched?
    var body: some View {
        List {
            if library.recent.isEmpty { Text("还没有观看记录").foregroundStyle(.secondary) }
            ForEach(library.recent) { item in
                HStack(spacing: 14) {
                    Button { playing = item } label: {
                        Image(systemName: "play.circle.fill").font(.title).foregroundStyle(MailStyle.green)
                    }.buttonStyle(.plain).accessibilityLabel("播放" + item.video.title)
                    NavigationLink(destination: DetailView(video: item.video, returnTitle: "返回观看历史")) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.video.title).font(.headline)
                            Text(item.episode.name + " · " + item.status + " · " + item.video.source.name)
                                .font(.caption).foregroundStyle(.secondary)
                            if item.duration > 0 {
                                ProgressView(value: min(1, item.seconds / item.duration)).tint(MailStyle.green)
                            }
                        }
                    }
                }.padding(.vertical, 6).swipeActions {
                    Button("删除", role: .destructive) { library.remove(item.id) }
                }
            }
        }
        .navigationTitle("观看历史").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            Button("清空") { clear = true }.disabled(library.recent.isEmpty)
        }
        .confirmationDialog("清空本机观看历史？", isPresented: $clear) {
            Button("清空", role: .destructive) { library.remove() }
        }
        .fullScreenCover(item: $playing) { row in PlayerScreen(video: row.video, episode: row.episode) }
    }
}
