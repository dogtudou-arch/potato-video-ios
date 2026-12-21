import AVFoundation

@main
struct OfflinePlaybackRecoveryTests {
    @MainActor static func main() async {
        var monitor = OfflinePlaybackRecovery()
        for i in 0..<24 {
            precondition(!monitor.needsHelp(now: Double(i)/2, position: nil, failed: false))
        }
        precondition(monitor.needsHelp(now: 12, position: nil, failed: false))
        _ = monitor.needsHelp(now: 12.5, position: 22, failed: false)
        precondition(!monitor.needsHelp(now: 13, position: 22.5, failed: false))
        monitor.suspend()
        precondition(!monitor.needsHelp(now: 900, position: 22.5, failed: false))
        precondition(monitor.needsHelp(now: 901, position: 22.5, failed: true))

        await exercise(URL(fileURLWithPath: CommandLine.arguments[1]))
        if CommandLine.arguments.count > 2 {
            await exercise(URL(string: CommandLine.arguments[2])!)
        }
    }

    @MainActor static func exercise(_ url: URL) async {
        let transport = PlaybackTransport()
        transport.open(url, at: 10)
        let initial = transport.player!
        await requireMovement(transport, near: 10)
        transport.seek(to: 3)
        transport.seek(to: 5)
        transport.seek(to: 18)
        await requireMovement(transport, near: 18)
        precondition(transport.player === initial)
        transport.seek(to: 6)
        transport.pause()
        try? await Task.sleep(nanoseconds: 650_000_000)
        precondition(!transport.playing && initial.rate == 0)
        transport.play()
        await requireMovement(transport, near: 6)
        transport.beginInterruption()
        transport.pause()
        transport.endInterruption(shouldResume: true)
        precondition(!transport.playing && initial.rate == 0)
        transport.seek(to: 14)
        transport.open(url, at: 0)
        await requireMovement(transport, near: 0)
        transport.close()
        precondition(transport.player == nil && transport.pendingTarget == nil)
        print("AVPlayer \(url.pathExtension) resume / rapid seeks / pause / restart passed")
    }

    @MainActor static func requireMovement(_ transport: PlaybackTransport, near target: Double) async {
        let player = transport.player!
        // This is a silent test file. A command-line app has no on-screen
        // AVPlayerLayer to consume frames, so attach a real video output.
        let item = player.currentItem!
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        item.add(output)
        defer { item.remove(output) }
        var first: Double?
        var frames = 0
        for _ in 0..<150 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if transport.failed { fatalError("Player error: \(String(describing: player.currentItem?.error))") }
            let time = player.currentTime()
            if output.hasNewPixelBuffer(forItemTime: time),
               output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) != nil { frames += 1 }
            guard transport.pendingTarget == nil, player.timeControlStatus == .playing else { continue }
            let position = time.seconds
            if first == nil {
                precondition(abs(position - target) < 2.5, "Wrong target \(position), expected \(target)")
                first = position
            }
            if let first, position > first + 0.65 && frames > 1 { return }
        }
        fatalError("No progress near \(target): time \(player.currentTime().seconds), status \(player.timeControlStatus.rawValue), item \(item.status.rawValue), reason \(player.reasonForWaitingToPlay?.rawValue ?? "-"), frames \(frames), rate \(player.rate)")
    }
}
