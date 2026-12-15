import SwiftUI
import UIKit

// A weak, per-page measurement point in the same padded bounds as the normal
// observer. No GeometryReader/preference writes, no retained AIChatView, no
// callbacks from layoutSubviews, and no traversal of unrelated chat windows.
final class ComposerLayoutAnchor {
    weak var view: UIView?

    @MainActor func visibleHeight() -> CGFloat? {
        guard let view, let window = view.window, !view.isHidden else { return nil }
        let frame = view.convert(view.bounds, to: window)
        return ComposerRecovery.isVisible(frame, in: window.bounds) ? frame.height : nil
    }

}

struct ComposerAnchorView: UIViewRepresentable {
    let anchor: ComposerLayoutAnchor

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        anchor.view = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

extension AIChatView {
    // Changes only on entry, session/branch switches and lifecycle edges. A
    // retry never calls this function, including when the bar itself remounts.
    func restartComposerRecovery(active: Bool, reseed: Bool = false) {
        inputBarHealthProbe?.cancel()
        inputBarHealthProbe = nil
        inputBarHeightDebounce?.cancel()
        inputBarHeightDebounce = nil
        let eligible = active && isChatViewVisible && !isChatSearchActive && !hasOverlayPresented && !pageLeaveLatch.isLeaving
        inputBarRecovery.begin(active: eligible)
        guard eligible else { return }
        #if DEBUG
        guard remoteDeviceId == nil else { return } // fork banner instead of composer
        #endif
        if reseed { didSeedInputBarHeight = false }
        let token = inputBarRecovery.generation
        let session = vm.sessionId ?? vm.draftId
        let baseline = inputBarGeometryTick
        inputBarHealthProbe = Task { @MainActor in
            for delay in ComposerRecovery.delaysMS {
                do { try await Task.compat14Sleep(milliseconds: delay) } catch { return }
                guard !Task.isCancelled, token == inputBarRecovery.generation,
                      session == (vm.sessionId ?? vm.draftId), isChatViewVisible,
                      !pageLeaveLatch.isLeaving, !isChatSearchActive else { return }
                let reported = inputBarGeometryTick != baseline
                let measured = reported ? nil : composerAnchor.visibleHeight()
                let protectEditor = !reported && measured == nil && composerNeedsProtection
                let action = inputBarRecovery.next(token: token, eligible: !hasOverlayPresented,
                                                   reported: reported, measured: measured,
                                                   protected: protectEditor)
                switch action {
                case .stop: return
                case .reconcile(let height):
                    // A stationary bar may legitimately emit nothing even on
                    // re-entry. Repair the inset without touching its identity.
                    latestInputBarFrameH = height
                    composerLiveHeight.report(height)
                    didSeedInputBarHeight = true
                    if abs(inputBarHeight - height) > 0.5 {
                        inputBarHeight = height
                        AppLogger(category: "InputBarLayout").info("[InputBarHealth] repaired inset from mounted composer h=\(height)")
                    }
                    return
                case .requestLayout:
                    // A new background alone invalidates layout even when
                    // the previous anchor was detached. Never force a synchronous
                    // window layout or change the editor's identity here.
                    composerAnchor.view?.superview?.setNeedsLayout()
                    composerAnchor = ComposerLayoutAnchor()
                    // The next iteration is the one bounded post-layout check.
                    // A real bar should synchronously yield an observer result
                    // while it lays out; otherwise check its UIKit frame again.
                case .remount:
                    // Only the bar is keyed. The VM, input/attachment bindings,
                    // focus state, action relay and message list remain in place.
                    didSeedInputBarHeight = false
                    AppLogger(category: "InputBarLayout").info("[InputBarHealth] composer absent after relayout; rebuilding bar once")
                case .exhausted:
                    AppLogger(category: "InputBarLayout").error("[InputBarHealth] no visible composer after bounded recovery; preserving input and focus")
                    return
                }
            }
        }
    }

    private var composerNeedsProtection: Bool {
        if inputFocused || inputHasSelection || voiceVM.isEditingTranscript || speechManager.state == .recording { return true }
        if voiceInputActive && (voiceVM.state == .recording || voiceVM.state == .processing
            || voiceVM.hasUntranscribedAudio || voiceVM.isFinishingForSend
            || voiceVM.transcript != vm.inputText) { return true }
        // The focus binding can lag UIKit during an IME composition. Only
        // inspect responders on the exceptional path, never per frame.
        return Compat14FocusProbe.currentFirstResponder() is UITextInput
    }
}
