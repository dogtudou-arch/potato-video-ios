import SwiftUI

struct BufferedTimeline: View {
    @Binding var value: Double
    let buffered: Double
    let onEditingChanged: (Bool) -> Void

    @State private var grabOffset: CGFloat?
    @GestureState private var touching = false
    private let trackHeight: CGFloat = 5
    private var diameter: CGFloat { trackHeight * 1.5 }
    private var radius: CGFloat { diameter / 2 }

    init(value: Binding<Double>, buffered: Double, onEditingChanged: @escaping (Bool) -> Void) {
        _value = value
        self.buffered = buffered
        self.onEditingChanged = onEditingChanged
    }

    private func fraction(_ number: Double) -> Double {
        number.isFinite ? min(1, max(0, number)) : 0
    }

    var body: some View {
        GeometryReader { bounds in
            let length = max(1, bounds.size.width - 2 * radius)
            let played = length * CGFloat(fraction(value))
            let loaded = length * CGFloat(fraction(buffered))
            ZStack(alignment: .leading) {
                ZStack(alignment: .leading) {
                    Color(white: 0.29)
                    Color(white: 0.62).frame(width: loaded)
                    Color.white.frame(width: played)
                }
                .frame(width: length, height: trackHeight)
                .clipShape(Capsule())
                .padding(.horizontal, radius)
                Circle().fill(.white)
                    .frame(width: diameter, height: diameter)
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    .offset(x: played)
            }
            // Lower only the visible track. Keep the full 44pt drag area
            // separate from the playback buttons directly underneath.
            .offset(y: 8)
            .frame(width: bounds.size.width, height: bounds.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .updating($touching) { _, active, _ in active = true }
                .onChanged { drag in
                    if grabOffset == nil {
                        let delta = drag.startLocation.x - (radius + played)
                        grabOffset = abs(delta) <= 10 ? delta : 0
                        onEditingChanged(true)
                    }
                    value = fraction(Double((drag.location.x - radius - (grabOffset ?? 0)) / length))
                }
                .onEnded { _ in finishEditing() })
        }
        .frame(height: 44)
        // A cancelled gesture can reset GestureState without invoking onEnded.
        .onChange(of: touching) { active in
            if !active { finishEditing() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("播放进度")
        .accessibilityValue(Text(fraction(value), format: .percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { direction in
            guard grabOffset == nil else { return }
            let target: Double
            switch direction {
            case .increment: target = fraction(value + 0.05)
            case .decrement: target = fraction(value - 0.05)
            @unknown default: return
            }
            guard target != value else { return }
            onEditingChanged(true)
            value = target
            onEditingChanged(false)
        }
    }

    private func finishEditing() {
        guard grabOffset != nil else { return }
        grabOffset = nil
        onEditingChanged(false)
    }
}
