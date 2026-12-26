import SwiftUI

// The compact label is separate from the title so opening an episode list
// never requires first choosing a source.
struct SourceBadge: View {
    let video: Video
    var expandable = true

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "square.3.layers.3d")
            Text(video.shortSourceName)
            if expandable { Image(systemName: "chevron.down").font(.system(size: 11, weight: .medium)) }
        }
        .font(.system(size: 14))
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((expandable ? "切换片源，当前" : "片源") + video.source.name)
    }
}

struct SourceButton: View {
    let video: Video
    let options: [Video]
    var discover = false
    let select: (Video, [Video]) -> Void
    @State private var open = false

    var body: some View {
        Group {
            if options.count > 1 || discover {
                Button { open = true } label: { SourceBadge(video: video) }
                    .buttonStyle(.plain)
            } else {
                SourceBadge(video: video, expandable: false)
            }
        }
        .foregroundStyle(Theme.muted)
        .sheet(isPresented: $open) {
            SourceMenu(video: video, options: options, discover: discover,
                       close: { open = false }, select: select)
                .presentationDetents([.height(CGFloat(min(6, max(discover ? 5 : 2, options.count)) * 56 + 102)), .large])
                .presentationDragIndicator(.visible)
        }
    }
}

struct SourceMenu: View {
    let video: Video
    let options: [Video]
    let discover: Bool
    let close: () -> Void
    let select: (Video, [Video]) -> Void
    @State private var extra: [Video] = []
    @State private var loading = false

    var body: some View {
        let choices = VideoGroup.containing(video, in: options + extra).videos
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("切换片源").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.ink)
                    Text(video.title + " · \(choices.count) 个片源")
                        .font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .medium))
                        .frame(width: 32, height: 32).background(Color(white: 0.93), in: Circle())
                        .frame(width: 44, height: 44)
                }
                .foregroundStyle(Theme.muted).accessibilityLabel("关闭")
            }
            .padding(.top, 22).padding(.bottom, 12)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(choices) { choice in
                        Divider()
                        optionRow(choice, choices: choices)
                    }
                    if loading {
                        ProgressView("正在查找其他片源…").padding()
                    } else if choices.count == 1 {
                        Text("暂未找到其他匹配的片源").font(.subheadline).foregroundStyle(Theme.muted).padding()
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .background(Color(white: 0.99))
        .environment(\.colorScheme, .light)
        .task {
            // History and old favourites may contain only a single source.
            // Query other providers only after the user opens the selector.
            guard discover, choices.count == 1 else { return }
            loading = true
            defer { loading = false }
            await withTaskGroup(of: [Video].self) { group in
                for source in Source.all where source.url != video.source.url {
                    group.addTask { (try? await VideoAPI.search(video.title, source: source)) ?? [] }
                }
                for await batch in group {
                    guard !Task.isCancelled else { return }
                    extra.append(contentsOf: batch.filter { VideoGroup.sameWork(video, $0) })
                }
            }
        }
    }

    private func optionRow(_ item: Video, choices: [Video]) -> some View {
        let active = item.id == video.id
        let summary = [item.remarks, item.quality].filter { !$0.isEmpty }.joined(separator: " · ")
        return Button {
            close()
            if !active { select(item, choices) }
        } label: {
            HStack(spacing: 8) {
                Text(item.source.name).font(.system(size: 15, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? MailStyle.green : Theme.ink)
                Spacer(minLength: 0)
                Text(summary).font(.system(size: 13)).foregroundStyle(active ? MailStyle.green : Theme.muted)
                    .multilineTextAlignment(.trailing).lineLimit(2)
                Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(MailStyle.green).opacity(active ? 1 : 0)
            }
            .frame(minHeight: 55).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }
}
