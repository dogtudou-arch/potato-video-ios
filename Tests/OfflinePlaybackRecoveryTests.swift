@main
struct OfflinePlaybackRecoveryTests {
    static func main() {
        var monitor = OfflinePlaybackRecovery()
        // A seek with no completion must not be masked by an old playback time.
        for i in 0..<12 {
            precondition(monitor.observe(now: Double(i)/2, position: nil, failed: false) == .none)
        }
        precondition(monitor.observe(now: 6, position: nil, failed: false) == .reopen)
        precondition(monitor.observe(now: 7, position: 241, failed: false) == .none)
        precondition(monitor.observe(now: 9.5, position: 241, failed: false) == .resume)
        precondition(monitor.observe(now: 11, position: 241, failed: false) == .none)
        precondition(monitor.observe(now: 13, position: 241, failed: false) == .stop)

        monitor = OfflinePlaybackRecovery()
        precondition(monitor.observe(now: 0, position: 32, failed: true) == .reopen)
        for i in 1...24 {
            let t = Double(i)/2
            precondition(monitor.observe(now: t, position: 32+t, failed: false) == .none)
        }
        // A long pause or a trip to the background is never counted as a stall.
        monitor.suspend()
        precondition(monitor.observe(now: 900, position: 44, failed: false) == .none)
        precondition(monitor.observe(now: 903, position: 44, failed: false) == .resume)
        precondition(monitor.observe(now: 906, position: 44, failed: false) == .reopen)
        precondition(monitor.observe(now: 907, position: nil, failed: true) == .stop)
        print("Offline recovery checks passed")
    }
}
