import SwiftUI

struct DownloadPicker: View {
    let video: Video
    let episodes: [Episode]
    @ObservedObject private var downloads = OfflineLibrary.shared
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List(episodes) { ep in
                let item = downloads.item(video, ep)
                Button { Task { await downloads.enqueue(video, ep) } } label: {
                    HStack {
                        Text(ep.name).foregroundStyle(.primary)
                        Spacer()
                        Text(item?.verifyOnly == true && item?.path == nil ? "检查本机" : item?.error != nil ? "重试" : item?.status ?? "下载").font(.subheadline)
                    }
                }.disabled(item != nil && item?.error == nil)
            }
            .navigationTitle("下载选集").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }.tint(MailStyle.green)
    }
}

struct DownloadList: View {
    @ObservedObject private var downloads = OfflineLibrary.shared
    @State private var playing: SavedEpisode?
    @State private var deleting: SavedEpisode?
    @State private var cleanup: SavedEpisode?
    var body: some View {
        List {
            if downloads.items.isEmpty {
                Text("暂无下载，可在影片详情页点击「下载选集」").foregroundStyle(.secondary)
            }
            ForEach(downloads.items) { item in
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.video.title).font(.headline)
                    Text(item.episode.name + " · " + item.status).font(.subheadline).foregroundStyle(.secondary)
                    if item.error == nil && item.path == nil { ProgressView(value: item.progress) }
                    HStack {
                        if item.file != nil {
                            Button("播放") { playing = item }
                        } else if item.error != nil || item.path != nil {
                            Button(item.verifyOnly == true ? "检查本机" : "重试") { Task { await downloads.enqueue(item.video, item.episode) } }
                        }
                        Spacer()
                        Button(item.error == nil && item.path == nil ? "取消下载" : "删除", role: .destructive) {
                            deleting = item
                        }
                    }.buttonStyle(.borderless)
                    if let copies = item.copies, !copies.isEmpty, item.file != nil {
                        Button("清理重复副本（\(copies.count)）") { cleanup = item }.buttonStyle(.borderless)
                            .font(.subheadline)
                    }
                }.padding(.vertical, 6)
            }
        }
        .navigationTitle("下载管理").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar).tint(MailStyle.green)
        .onAppear { downloads.restoreExisting() }
        .alert("清理重复副本？", isPresented: Binding(get: { cleanup != nil }, set: { if !$0 { cleanup = nil } }), presenting: cleanup) { item in
            Button("仅清理重复副本", role: .destructive) { downloads.removeCopies(item) }
            Button("取消", role: .cancel) { }
        } message: { _ in Text("保留当前播放用的主文件，只移除同一集的重复文件。建议先确认可以离线播放。") }
        .alert("下载管理", isPresented: Binding(get: { downloads.fileError != nil }, set: { if !$0 { downloads.fileError = nil } })) {
            Button("好") { downloads.fileError = nil }
        } message: { Text(downloads.fileError ?? "") }
        .alert("移除这项下载？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
            Button("移除", role: .destructive) { downloads.remove(item) }
            Button("返回", role: .cancel) {}
        } message: { item in Text(item.video.title + " · " + item.episode.name + ((item.copies ?? []).isEmpty ? "" : "（含全部副本）")) }
        .fullScreenCover(item: $playing) { row in PlayerScreen(video: row.video, episode: row.episode, download: row) }
    }
}
