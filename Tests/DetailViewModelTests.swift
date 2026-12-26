import Foundation

@main
struct DetailViewModelTests {
    @MainActor static func main() async {
        let choices = (0..<4).map {
            Video(source: Source.all[$0], vodID: "fixture", title: "演示剧",
                  year: "2026", remarks: "", version: "")
        }
        let original = Episode(name: "第1集", url: URL(string: "https://example.invalid/original")!)
        let stale = Episode(name: "第1集", url: URL(string: "https://example.invalid/stale")!)
        let latest = Episode(name: "第1集", url: URL(string: "https://example.invalid/latest")!)
        var pending: CheckedContinuation<[Episode], Never>?
        var remembered: [Video] = []
        var requests = 0
        let model = DetailViewModel(video: choices[0], alternatives: choices) { source in
            requests += 1
            if source == choices[0] { return [original] }
            if source == choices[1] {
                return await withCheckedContinuation { pending = $0 }
            }
            if source == choices[2] { return [latest] }
            throw URLError(.notConnectedToInternet)
        }

        await model.load { remembered.append($0) }
        precondition(model.video == choices[0] && model.episodes == [original])
        precondition(model.phase == .ready && remembered.isEmpty)

        // The older request returns successfully after the newer one, without cancellation.
        model.select(choices[1], choices: choices)
        let slow = Task { @MainActor in await model.load { remembered.append($0) } }
        let deadline = Date().addingTimeInterval(5)
        while pending == nil && Date() < deadline { await Task.yield() }
        guard let response = pending else { fatalError("Delayed request did not start") }
        model.select(choices[2], choices: choices)
        await model.load { remembered.append($0) }
        response.resume(returning: [stale])
        await slow.value
        precondition(model.video == choices[2] && model.episodes == [latest])
        precondition(model.phase == .ready && remembered == [choices[2]])

        model.select(choices[3], choices: choices)
        await model.load { remembered.append($0) }
        guard case .failed = model.phase else { fatalError("Expected failure when offline") }
        precondition(model.video == choices[2] && model.episodes == [latest])
        precondition(remembered == [choices[2]])

        // A player switch supplies a complete playlist. Reappearing must not request it again.
        let before = requests
        model.applyPlaybackSource(choices[0], episodes: [original], choices: choices)
        await model.load { remembered.append($0) }
        precondition(model.phase == .ready && model.video == choices[0] && model.episodes == [original])
        precondition(before == requests && remembered == [choices[2]])

        let empty = DetailViewModel(video: choices[0], alternatives: choices) { _ in [] }
        await empty.load { _ in fatalError("An empty playlist cannot be preferred") }
        guard case .failed = empty.phase else { fatalError("Expected empty playlist failure") }
        precondition(empty.episodes.isEmpty)
        print("Detail source selection, stale response, rollback and player handoff passed")
    }
}
