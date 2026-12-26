import SwiftUI

// The movie always occupies the full window. Map the window's cutouts to
// the rotated controls only, so asymmetric safe areas cannot move the movie.
struct PlaybackCanvas {
    let center: CGPoint
    let size: CGSize
    let angle: Double
    let controls: EdgeInsets
    let landscape: Bool

    init(window: CGSize, safe: EdgeInsets, landscape: Bool) {
        self.landscape = landscape
        center = CGPoint(x: window.width / 2, y: window.height / 2)
        if landscape == (window.width > window.height) {
            size = window
            angle = 0
            controls = safe
        } else {
            size = CGSize(width: window.height, height: window.width)
            angle = landscape ? 90 : -90
            controls = landscape
                ? EdgeInsets(top: safe.trailing, leading: safe.top, bottom: safe.leading, trailing: safe.bottom)
                : EdgeInsets(top: safe.leading, leading: safe.bottom, bottom: safe.trailing, trailing: safe.top)
        }
    }
}
