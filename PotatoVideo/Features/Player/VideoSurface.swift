import AVFoundation
import Combine
import SwiftUI
import UIKit

struct VideoSurface: UIViewRepresentable {
    let player: AVPlayer?

    final class Surface: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        SourcePreparation.attach(player, to: view.playerLayer)
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        SourcePreparation.attach(player, to: view.playerLayer)
    }
}
