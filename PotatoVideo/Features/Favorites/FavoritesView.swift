import SwiftUI

private struct CollectionPage<Items: View>: View {
    let title: String
    let backLabel: String
    let empty: Bool
    @Binding var editing: Bool
    var create: (() -> Void)? = nil
    let clear: () -> Void
    @ViewBuilder let items: () -> Items
    @Environment(\.dismiss) private var dismiss

    private var columns: [GridItem] {
        if UIDevice.current.userInterfaceIdiom == .pad {
            return [GridItem(.adaptive(minimum: 158, maximum: 216), spacing: 14)]
        }
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: 2)
    }

    var body: some View {
        ZStack {
            FrostedBackground()
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    BackArrow(label: backLabel) { dismiss() }
                    Text(verbatim: title).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.75)
                    Spacer(minLength: 0)
                    if !empty {
                        if editing {
                            Button(action: clear) {
                                Image(systemName: "trash").foregroundStyle(.red).frame(width: 44, height: 44)
                            }.accessibilityLabel("全部删除")
                        }
                        Button(editing ? "完成" : "编辑") { editing.toggle() }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(editing ? MailStyle.green : Theme.ink)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    if let create, !editing {
                        Button(action: create) {
                            Image(systemName: "plus").font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(.white).frame(width: 40, height: 40)
                                .background(MailStyle.green, in: Circle())
                                .frame(width: 44, height: 44).contentShape(Circle())
                        }.accessibilityLabel("新建收藏")
                    }
                }
                .padding(.horizontal, 18).padding(.top, 18)
                if empty {
                    VStack(spacing: 12) {
                        Image(systemName: create == nil ? "film" : "star")
                            .font(.system(size: 34, weight: .medium)).foregroundStyle(MailStyle.green)
                            .frame(width: 76, height: 76).background(.white.opacity(0.78), in: Circle())
                        Text(create == nil ? "还没有收藏的影片" : "还没有收藏").font(.headline)
                        Text(create == nil ? "播放时点右上角的星标添加收藏" : "点右上角的 + 新建收藏")
                            .font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 14) { items() }
                            .padding(.horizontal, 18).padding(.vertical, 8)
                    }
                }
            }
            .frame(maxWidth: 760, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(Theme.ink).buttonStyle(.plain)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

private struct CollectionTile: View {
    let title: String
    let description: String
    let index: Int
    let isVideo: Bool
    private static let accents = [
        Color(red: 0.04, green: 0.53, blue: 0.44), Color(red: 0.89, green: 0.39, blue: 0.24),
        Color(red: 0.30, green: 0.46, blue: 0.78), Color(red: 0.53, green: 0.40, blue: 0.74)
    ]
    private var accent: Color { Self.accents[index % Self.accents.count] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                LinearGradient(colors: [accent.opacity(0.10), accent.opacity(0.24)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                RoundedRectangle(cornerRadius: 11).fill(accent.opacity(0.30))
                    .frame(width: 56, height: 54).rotationEffect(.degrees(-12)).offset(x: -5, y: -3)
                RoundedRectangle(cornerRadius: 11).fill(.white.opacity(0.95))
                    .frame(width: 56, height: 54).rotationEffect(.degrees(-5)).offset(y: -1)
                RoundedRectangle(cornerRadius: 11).fill(accent.gradient).frame(width: 56, height: 50)
                    .overlay {
                        Image(systemName: isVideo ? "play.fill" : "star.fill")
                            .font(.system(size: 23, weight: .semibold)).foregroundStyle(.white)
                    }
                    .shadow(color: accent.opacity(0.20), radius: 5, y: 4)
                    .offset(x: 3, y: 4)
            }
            .frame(height: 104).clipShape(RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: title).font(.system(size: 18, weight: .semibold))
                    .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                HStack(spacing: 5) {
                    Text(verbatim: description).font(.system(size: 14)).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                }.foregroundStyle(Theme.muted)
            }.padding(.horizontal, 8).padding(.top, 11).padding(.bottom, 9)
        }
        .padding(5).background(.white.opacity(0.93), in: RoundedRectangle(cornerRadius: 18))
        .contentShape(RoundedRectangle(cornerRadius: 18))
    }
}

private struct EditableTile<Destination: View>: View {
    let tile: CollectionTile
    let editing: Bool
    let remove: () -> Void
    @ViewBuilder let destination: () -> Destination
    var body: some View {
        NavigationLink(destination: destination()) { tile }
            .disabled(editing)
            .overlay(alignment: .topTrailing) {
                if editing {
                    Button(action: remove) {
                        Image(systemName: "minus.circle.fill").font(.system(size: 25))
                            .symbolRenderingMode(.palette).foregroundStyle(.white, .red)
                            .frame(width: 44, height: 44)
                    }.accessibilityLabel("删除" + tile.title)
                }
            }
    }
}

struct FavoritesView: View {
    @EnvironmentObject private var favorites: FavoritesStore
    @State private var editing = false
    @State private var confirmingClear = false
    @State private var showingNewFolder = false
    @State private var folderName = ""
    @State private var removing: FavoriteFolder?

    var body: some View {
        CollectionPage(title: "我的收藏", backLabel: "返回设置", empty: favorites.folders.isEmpty,
                       editing: $editing, create: { folderName = ""; showingNewFolder = true },
                       clear: { confirmingClear = true }) {
            ForEach(Array(favorites.folders.enumerated()), id: \.element.id) { index, folder in
                EditableTile(tile: CollectionTile(title: folder.name, description: "\(folder.videos.count) 部影片",
                                                index: index, isVideo: false),
                             editing: editing, remove: { removing = folder }) {
                    FolderView(folderID: folder.id)
                }
            }
        }
        .alert("新建收藏", isPresented: $showingNewFolder) {
            TextField("收藏名称", text: $folderName)
            Button("创建") { _ = favorites.createFolder(folderName) }
                .disabled(folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("取消", role: .cancel) { }
        }
        .alert("删除收藏？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { folder in
            Button("删除", role: .destructive) {
                favorites.deleteFolder(folder.id)
                if favorites.folders.isEmpty { editing = false }
            }
            Button("取消", role: .cancel) { }
        } message: { folder in Text("将删除「\(folder.name)」和其中的收藏记录。") }
        .confirmationDialog("删除全部收藏及其中的影片？", isPresented: $confirmingClear) {
            Button("全部删除", role: .destructive) { favorites.clearFolders(); editing = false }
        }
    }
}

struct FolderView: View {
    let folderID: UUID
    @EnvironmentObject private var favorites: FavoritesStore
    @State private var editing = false
    @State private var confirmingClear = false
    @State private var removing: Video?
    private var folder: FavoriteFolder? { favorites.folders.first { $0.id == folderID } }

    var body: some View {
        let videos = folder?.videos ?? []
        CollectionPage(title: folder?.name ?? "收藏", backLabel: "返回我的收藏", empty: videos.isEmpty,
                       editing: $editing, clear: { confirmingClear = true }) {
            ForEach(Array(videos.enumerated()), id: \.element.id) { index, video in
                let count = folder?.markedEpisodeKeys(for: video).count ?? 0
                let details = video.details.isEmpty ? video.source.name : video.details
                EditableTile(tile: CollectionTile(title: video.title,
                                                description: count > 0 ? "已收藏 \(count) 集" : details,
                                                index: index, isVideo: true),
                             editing: editing, remove: { removing = video }) {
                    DetailView(video: video, returnTitle: "返回收藏列表", folderID: folderID)
                }
            }
        }
        .alert("移除影片？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { video in
            Button("移除", role: .destructive) {
                favorites.remove(video, from: folderID)
                if folder?.videos.isEmpty != false { editing = false }
            }
            Button("取消", role: .cancel) { }
        } message: { video in Text("将「\(video.title)」从这项收藏移除。") }
        .confirmationDialog("清空这项收藏中的影片？", isPresented: $confirmingClear) {
            Button("清空", role: .destructive) {
                for video in videos { favorites.remove(video, from: folderID) }
                editing = false
            }
        }
    }
}
