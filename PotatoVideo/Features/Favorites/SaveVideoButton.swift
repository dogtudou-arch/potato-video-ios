import SwiftUI

struct SaveVideoButton: View {
    @EnvironmentObject private var favorites: FavoritesStore
    let video: Video
    @State private var picking = false
    @State private var creating = false
    @State private var name = ""

    var body: some View {
        let saved = favorites.folders.contains { favorites.contains(video, in: $0.id) }
        Button { picking = true } label: {
            Label(saved ? "已收藏" : "加入收藏", systemImage: saved ? "star.fill" : "star")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(saved ? MailStyle.green : Theme.coral, in: RoundedRectangle(cornerRadius: 15))
                .contentShape(Rectangle())
        }
        .layoutPriority(1)
        .sheet(isPresented: $picking) {
            NavigationStack {
                List {
                    Section {
                        if favorites.folders.isEmpty {
                            Button { create("默认收藏") } label: { Label("默认收藏", systemImage: "star") }
                        }
                        ForEach(favorites.folders) { folder in
                            let included = favorites.contains(video, in: folder.id)
                            Button {
                                favorites.add(video, to: folder.id)
                                picking = false
                            } label: {
                                HStack {
                                    Label(folder.name, systemImage: included ? "star.fill" : "star")
                                    Spacer()
                                    if included { Image(systemName: "checkmark") }
                                }
                            }.disabled(included)
                        }
                        Button { name = ""; creating = true } label: { Label("新建收藏", systemImage: "plus") }
                    } header: { Text(verbatim: video.title).textCase(nil) }
                }
                .navigationTitle("加入收藏").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { picking = false } } }
                .alert("新建收藏", isPresented: $creating) {
                    TextField("收藏名称", text: $name)
                    Button("创建并收藏") { create(name) }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("取消", role: .cancel) {}
                }
            }
            .presentationDetents([.medium, .large]).tint(MailStyle.green)
        }
    }

    private func create(_ name: String) {
        if let id = favorites.createFolder(name) {
            favorites.add(video, to: id)
            picking = false
        }
    }
}
