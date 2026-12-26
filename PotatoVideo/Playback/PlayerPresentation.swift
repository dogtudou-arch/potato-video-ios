import Foundation
import Combine

enum EpisodePanelMode {
    case download, favorite
    var title: String { self == .download ? "下载选集" : "收藏选集" }
    var action: String { self == .download ? "下载" : "收藏" }
}


/// The player can show one picker at a time. Keep overlay tasks independent
/// of the lifetime of a SwiftUI view value and cancel them when leaving.
@MainActor final class PlayerPresentation: ObservableObject {
    enum Overlay: Equatable {
        case sources, playlist, settings, speed
        case episodes(EpisodePanelMode)
    }

    @Published private(set) var overlay: Overlay?
    @Published private(set) var controlsVisible = true
    @Published private(set) var hint: String?
    @Published private(set) var showSwitchOverlay = false
    private(set) var overlayID = UUID()
    private var hideTask: Task<Void, Never>?
    private var hintTask: Task<Void, Never>?
    private var switchDelay: Task<Void, Never>?

    var showingSidePanel: Bool { overlay != nil && !pickingSource }
    var pickingSource: Bool { overlay == .sources }
    var panel: EpisodePanelMode? {
        if case .episodes(let mode) = overlay { return mode }
        return nil
    }

    func present(_ overlay: Overlay) {
        hideTask?.cancel()
        clearHint()
        overlayID = UUID()
        self.overlay = overlay
    }

    func close(message: String? = nil) {
        overlayID = UUID()
        overlay = nil
        if let message { flash(message, duration: 1_500_000_000) }
    }

    func flash(_ value: String, duration: UInt64 = 1_000_000_000) {
        hintTask?.cancel()
        hint = value
        hintTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: duration)
            if !Task.isCancelled { self?.hint = nil }
        }
    }

    func keepVisible() {
        hideTask?.cancel()
        controlsVisible = true
    }

    func toggle(playing: Bool) {
        guard overlay == nil else { return }
        controlsVisible.toggle()
        scheduleHide(playing: playing)
    }

    func scheduleHide(playing: Bool) {
        hideTask?.cancel()
        guard overlay == nil, controlsVisible, playing else { return }
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled { self?.controlsVisible = false }
        }
    }

    func beginSwitch(automatic: Bool) {
        hideTask?.cancel()
        clearHint()
        showSwitchOverlay = !automatic
        guard automatic else { return }
        switchDelay = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            if !Task.isCancelled { self?.showSwitchOverlay = true }
        }
    }

    func endSwitch() {
        switchDelay?.cancel()
        showSwitchOverlay = false
    }

    func clearHint() {
        hintTask?.cancel()
        hint = nil
    }

    func stop() {
        hideTask?.cancel()
        endSwitch()
        clearHint()
        close()
    }
}
