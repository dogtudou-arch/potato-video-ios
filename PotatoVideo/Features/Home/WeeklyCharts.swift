import SwiftUI
import UIKit

private struct RankedTitle: Codable, Identifiable {
    let title: String
    let cover: URL
    let rank: Int
    let score: String?
    var id: String { title + cover.absoluteString }
}

private struct Poster: View {
    let item: RankedTitle
    @State private var image: UIImage?
    var body: some View {
        Color(red: 0.84, green: 0.9, blue: 0.88)
            .aspectRatio(0.7, contentMode: .fit)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else {
                    LinearGradient(colors: [Theme.ink, MailStyle.green], startPoint: .topLeading, endPoint: .bottomTrailing)
                    VStack(spacing: 9) {
                        Image(systemName: "film").font(.title2)
                        Text(verbatim: item.title).font(.subheadline.bold()).lineLimit(3).minimumScaleFactor(0.72)
                            .multilineTextAlignment(.center)
                    }.foregroundStyle(.white).padding(8)
                }
            }
            .clipped()
            .overlay(alignment: .topLeading) {
                Text(String(format: "%02d", item.rank)).font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white).padding(5)
                    .background(item.rank <= 3 ? Theme.coral : Theme.ink.opacity(0.84), in: RoundedRectangle(cornerRadius: 7))
                    .padding(5)
            }
            .overlay(alignment: .topTrailing) {
                if let score = item.score {
                    Text("★ " + score).font(.system(size: 11, weight: .bold)).foregroundStyle(.yellow)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.black.opacity(0.72), in: Capsule()).padding(5)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .task(id: item.cover) {
                var req = URLRequest(url: item.cover, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 12)
                if item.cover.host?.hasSuffix(".doubanio.com") == true {
                    req.setValue("https://movie.douban.com/", forHTTPHeaderField: "Referer")
                }
                if let (data, _) = try? await URLSession.shared.data(for: req),
                   !Task.isCancelled, let original = UIImage(data: data) {
                    image = original.preparingThumbnail(of: CGSize(width: 400, height: 590)) ?? original
                }
            }
    }
}

struct WeeklyCharts: View {
    @Binding var selected: Int
    let search: (String) -> Void
    @State private var retry = 0
    @State private var rows = [RankedTitle]()
    @State private var loading = true
    @State private var failed = false
    private static let titles = ["电影周榜", "国产剧周榜", "海外剧周榜", "国内综艺", "海外综艺", "百度热播剧"]
    private static let paths = ["douban/weekly/movie","douban/weekly/tv_chinese","douban/weekly/tv_global",
                                "douban/weekly/show_chinese","douban/weekly/show_global","baidu/teleplay"]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Self.titles.indices, id: \.self) { i in
                            Button(Self.titles[i]) {
                                selected = i
                                withAnimation { reader.scrollTo(i, anchor: .center) }
                            }
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(selected == i ? Color.white : Theme.ink)
                            .padding(.horizontal, 14).frame(height: 40)
                            .background(selected == i ? MailStyle.green : .white.opacity(0.84), in: Capsule())
                            .id(i)
                        }
                    }
                }.onAppear { reader.scrollTo(selected, anchor: .center) }
            }
            if loading && rows.isEmpty { ProgressView().frame(maxWidth: .infinity).padding() }
            if failed {
                HStack {
                    Text(rows.isEmpty ? "榜单暂时无法加载" : "正在显示上次的榜单").font(.subheadline)
                    Button("重试") { retry += 1 }.foregroundStyle(MailStyle.green)
                }.foregroundStyle(Theme.ink)
            }
            LazyVGrid(columns: UIDevice.current.userInterfaceIdiom == .pad ? [GridItem(.adaptive(minimum: 128, maximum: 168), spacing: 10)] : Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 14) {
                ForEach(rows) { row in
                    Button {
                        search(row.title)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Poster(item: row)
                            Text(verbatim: row.title).font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Theme.ink).lineLimit(2, reservesSpace: true)
                                .multilineTextAlignment(.leading).padding(.horizontal, 4)
                        }.padding(4).background(.white.opacity(0.82), in: RoundedRectangle(cornerRadius: 15))
                    }.buttonStyle(.plain).accessibilityLabel("搜索" + row.title)
                }
            }
        }
        .task(id: "\(selected)/\(retry)") { await load(selected) }
    }

    @MainActor private func load(_ index: Int) async {
        let key = "weekly-v1-" + Self.paths[index]
        let prefs = UserDefaults.standard
        rows = (try? JSONDecoder().decode([RankedTitle].self, from: prefs.data(forKey: key) ?? Data())) ?? []
        failed = false
        loading = true
        if !rows.isEmpty && Date().timeIntervalSince1970 - prefs.double(forKey: key + "-time") < 3600 {
            loading = false
            return
        }
        for base in ["https://60s.crystelf.top/v2/", "https://60s.viki.moe/v2/"] {
            do {
                let url = URL(string: base + Self.paths[index])!
                let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 8))
                guard !Task.isCancelled, index == selected else { return }
                guard (response as? HTTPURLResponse)?.statusCode == 200,
                      let json = try JSONSerialization.jsonObject(with: data) as? [String:Any],
                      let list = json["data"] as? [[String:Any]] else { continue }
                var seen = Set<String>()
                let result = list.prefix(30).compactMap { entry -> RankedTitle? in
                    guard let title = entry["title"] as? String, !title.isEmpty,
                          let address = entry["cover"] as? String, let cover = URL(string: address),
                          cover.scheme == "https", let host = cover.host,
                          host.hasSuffix(".doubanio.com") || host.hasSuffix(".bdstatic.com"),
                          seen.insert(title).inserted else { return nil }
                    let rating = (entry["rating"] as? NSNumber)?.doubleValue ?? Double(entry["rating"] as? String ?? "") ?? 0
                    return RankedTitle(title: title, cover: cover, rank: seen.count, score: rating > 0 ? String(format: "%.1f",rating) : nil)
                }
                if result.isEmpty { continue }
                rows = result
                loading = false
                prefs.set(try? JSONEncoder().encode(result), forKey: key)
                prefs.set(Date().timeIntervalSince1970, forKey: key + "-time")
                return
            } catch { if Task.isCancelled { return } }
        }
        if !Task.isCancelled && index == selected { loading = false; failed = true }
    }
}
