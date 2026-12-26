import AVFoundation
import Network

// Configure the AVPlayerItem that actually plays, including the item staged
// for a source or episode transition. Do not start a separate HTTP downloader.
enum StreamingBuffer {
    private static let network: NWPathMonitor = {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { _ in }
        monitor.start(queue: DispatchQueue(label: "potato.video.buffer-policy"))
        return monitor
    }()

    static func target(expensive: Bool, constrained: Bool) -> Double {
        constrained ? 15 : (expensive ? 30 : 90)
    }

    // Give the current stream priority. On metered paths only prepare
    // the next item when almost the entire tail is already playable.
    static func shouldPreload(duration: Double, position: Double, ahead: Double,
                              expensive: Bool, constrained: Bool) -> Bool {
        guard !constrained, duration.isFinite, duration > 0, position.isFinite,
              position > 0, ahead.isFinite, ahead > 0 else { return false }
        let remaining = duration - position
        let window = min(duration * 0.25, expensive ? 18 : 60)
        return remaining > 0 && remaining <= window && ahead + 0.5 >= min(remaining, 24)
    }

    static var permitsPreload: Bool {
        let path = network.currentPath
        return path.status == .satisfied && !path.isConstrained
    }

    static func canPreload(duration: Double, position: Double, ahead: Double) -> Bool {
        let path = network.currentPath
        return path.status == .satisfied &&
            shouldPreload(duration: duration, position: position, ahead: ahead,
                          expensive: path.isExpensive, constrained: path.isConstrained)
    }

    static func tune(_ item: AVPlayerItem) {
        let path = network.currentPath
        let seconds = target(expensive: path.isExpensive || path.status != .satisfied,
                             constrained: path.isConstrained)
        if item.preferredForwardBufferDuration != seconds {
            item.preferredForwardBufferDuration = seconds
        }
    }

    static func makeItem(_ url: URL) -> AVPlayerItem {
        let item = AVPlayerItem(url: url)
        if !url.isFileURL { tune(item) }
        return item
    }

    // Ranges left behind by a seek may be disconnected from the current
    // playhead. Only count media that can be played without crossing a hole.
    static func ahead(at position: Double, ranges: [CMTimeRange]) -> Double {
        guard position.isFinite, position >= 0 else { return 0 }
        var end = position
        for range in ranges.sorted(by: { $0.start.seconds < $1.start.seconds }) {
            let start = range.start.seconds
            let stop = range.end.seconds
            guard start.isFinite, stop.isFinite, stop > start else { continue }
            if start > end + 0.05 { break }
            end = max(end, stop)
        }
        return end - position
    }

    static func ahead(_ item: AVPlayerItem, at position: Double) -> Double {
        ahead(at: position, ranges: item.loadedTimeRanges.map { $0.timeRangeValue })
    }
}
