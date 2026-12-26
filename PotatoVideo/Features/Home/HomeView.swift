import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: VideoStore
    @State private var chartIndex = 0
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                FrostedBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        HStack(spacing: 4) {
                            Color.clear.frame(width: 48, height: 48).accessibilityHidden(true)
                            Spacer(minLength: 0)
                            HStack(spacing: 8) {
                                Image("Dog").resizable().scaledToFill()
                                    .frame(width: 52, height: 52)
                                    .clipShape(Circle())
                                Text("土豆视频").font(.system(size: 27, weight: .bold))
                                    .lineLimit(1).minimumScaleFactor(0.65).foregroundStyle(Theme.ink)
                            }
                            Spacer(minLength: 0)
                            SettingsLink()
                        }
                        .padding(.top, 16)

                        HStack(spacing: 10) {
                            TextField("你想看什么", text: $store.query)
                                .focused($searchFocused)
                                .submitLabel(.search)
                                .onSubmit(runSearch)
                                .padding(.leading, 15)
                                .padding(.trailing, store.query.isEmpty ? 15 : 48)
                                .frame(height: 54)
                                .background(.white.opacity(0.86), in: RoundedRectangle(cornerRadius: 18))
                                .overlay(alignment: .trailing) {
                                    if !store.query.isEmpty {
                                        Button {
                                            store.query = ""
                                            searchFocused = true
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 19))
                                                .symbolRenderingMode(.palette)
                                                .foregroundStyle(.white, Color(white: 0.6))
                                                .frame(width: 48, height: 54)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("清空搜索内容")
                                    }
                                }
                                .onChange(of: store.query) { value in
                                    if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        store.clearSearch()
                                    }
                                }
                            Button("搜索", action: runSearch)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 82, height: 54)
                                .background(Theme.coral, in: RoundedRectangle(cornerRadius: 15))
                        }

                        if store.showingResults {
                            resultsSection
                        } else {
                            WeeklyCharts(selected: $chartIndex) { title in
                                searchFocused = false
                                store.search(title)
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 36)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var resultsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("搜索结果")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Button("返回榜单") { searchFocused = false; store.query = ""; store.clearSearch() }
                    .font(.subheadline.bold()).foregroundStyle(MailStyle.green)
                if store.isSearching && !store.results.isEmpty {
                    ProgressView().tint(Theme.coral)
                }
            }
            if store.results.isEmpty {
                if store.isSearching {
                    ProgressView()
                        .tint(Theme.coral)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 30)
                } else {
                    Text(store.searchMessage)
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.muted)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.8), in: RoundedRectangle(cornerRadius: 16))
                }
            } else {
                ForEach(store.resultGroups) { group in
                    let video = group.preferred
                    HStack(spacing: 10) {
                        NavigationLink(destination: DetailView(video: video, alternatives: group.videos)) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(video.title)
                                    .font(.system(size: 16, weight: .semibold))
                                if !video.details.isEmpty {
                                    Text(video.details)
                                        .font(.system(size: 13))
                                        .foregroundStyle(Theme.muted)
                                }
                            }
                            .foregroundStyle(Theme.ink)
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        SourceButton(video: video, options: group.videos) { selected, _ in
                            store.rememberSource(selected, in: group)
                        }
                    }
                    .padding(.horizontal, 15).padding(.vertical, 14)
                    .background(.white.opacity(0.82), in: RoundedRectangle(cornerRadius: 16))
                }
            }
        }
    }

    private func runSearch() {
        searchFocused = false
        store.search(store.query)
    }
}

private struct SettingsLink: View {
    @AppStorage(DeveloperAPI.unreadKey) private var replies = 0
    @AppStorage(InboxEntry.key) private var saved = Data()
    var body: some View {
        let pending = replies > 0 || InboxEntry.items(saved).contains { !$0.read }
        NavigationLink(destination: SettingsScreen()) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 21, weight: .medium)).foregroundStyle(Theme.ink)
                .frame(width: 42, height: 42).background(.white.opacity(0.85), in: Circle())
                .overlay(alignment: .topTrailing) {
                    if pending {
                        Circle().fill(.red).frame(width: 10, height: 10)
                            .overlay(Circle().stroke(.white, lineWidth: 1.5)).padding(4)
                    }
                }.frame(width: 48, height: 48)
        }
        .accessibilityLabel(pending ? "设置，有未读消息或更新" : "设置").buttonStyle(.plain)
    }
}
