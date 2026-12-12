//
//  CompatPresentation.swift
//  Minis
//
//  iOS 15 compatibility layer — sheet detents and the drag indicator.
//
//  `presentationDetents` / `presentationDragIndicator` are iOS 16. iOS 15
//  sheets have exactly one height (`.large`, effectively), so the 15 branch is
//  a documented degradation: the sheet opens full height and the grabber is
//  whatever UIKit gives us. Everything else about the presentation
//  (interactiveDismissDisabled, content, callbacks) is unaffected.
//

import SwiftUI

// MARK: - Detents

/// Stand-in for iOS 16's `PresentationDetent`.
enum CompatPresentationDetent: Hashable {
    case medium
    case large
    case fraction(CGFloat)
    case height(CGFloat)

    @available(iOS 16.0, *)
    var native: PresentationDetent {
        switch self {
        case .medium: return .medium
        case .large: return .large
        case .fraction(let value): return .fraction(value)
        case .height(let value): return .height(value)
        }
    }
}

extension View {
    /// `presentationDetents(_:)` (iOS 16) — no-op on iOS 15.
    @ViewBuilder
    func compatDetents(_ detents: [CompatPresentationDetent]) -> some View {
        if #available(iOS 16.0, *) {
            self.presentationDetents(Set(detents.map { $0.native }))
        } else {
            self
        }
    }

    /// `presentationDetents(_:selection:)` (iOS 16).
    ///
    /// 15 has no detent concept, so the binding is simply never driven by the
    /// system; the sheet stays at its natural height.
    @ViewBuilder
    func compatDetents(
        _ detents: [CompatPresentationDetent],
        selection: Binding<CompatPresentationDetent>
    ) -> some View {
        if #available(iOS 16.0, *) {
            self.presentationDetents(
                Set(detents.map { $0.native }),
                selection: Binding<PresentationDetent>(
                    get: { selection.wrappedValue.native },
                    set: { newValue in
                        if let match = detents.first(where: { $0.native == newValue }) {
                            selection.wrappedValue = match
                        }
                    }
                )
            )
        } else {
            self
        }
    }

    /// `presentationDragIndicator(_:)` (iOS 16) — no-op on iOS 15.
    @ViewBuilder
    func compatDragIndicator(_ visibility: Compat14Visibility) -> some View {
        if #available(iOS 16.0, *) {
            self.presentationDragIndicator(visibility.nativeVisibility)
        } else {
            self
        }
    }
}

// `Compat14Visibility.nativeVisibility` is declared once, in
// Compat/CompatToolbar.swift; this file only consumes it.
