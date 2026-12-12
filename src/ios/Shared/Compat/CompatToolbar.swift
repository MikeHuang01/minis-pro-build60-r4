//
//  CompatToolbar.swift
//  Minis
//
//  iOS 15 compatibility layer — toolbar placements, toolbar background and
//  scroll indicators.
//
//  `.topBarTrailing` / `.topBarLeading` are iOS 16 renames of
//  `.navigationBarTrailing` / `.navigationBarLeading`; on iOS 15 the old names
//  still exist. The computed static members below resolve at runtime, so call
//  sites only swap the leading dot.
//
//  `ToolbarPlacement` (the `for:` label of `toolbarBackground`) and
//  `ScrollIndicatorVisibility` are iOS 16 types, so they cannot appear in a
//  signature that has to type-check on a 15.0 target — the compat enums below
//  stand in for them and are mapped under `#available`.
//

import SwiftUI
import UIKit

// MARK: - ToolbarItemPlacement

extension ToolbarItemPlacement {
    /// `ToolbarItemPlacement.topBarTrailing` (iOS 16) with a 15 fallback.
    static var compatTopBarTrailing: ToolbarItemPlacement {
        if #available(iOS 16.0, *) {
            return .topBarTrailing
        } else {
            return .navigationBarTrailing
        }
    }

    /// `ToolbarItemPlacement.topBarLeading` (iOS 16) with a 15 fallback.
    static var compatTopBarLeading: ToolbarItemPlacement {
        if #available(iOS 16.0, *) {
            return .topBarLeading
        } else {
            return .navigationBarLeading
        }
    }
}

// MARK: - ToolbarPlacement

/// Stand-in for iOS 16's `ToolbarPlacement` (the `for:` argument of
/// `toolbarBackground`). Only the cases the app actually names are modelled.
enum CompatToolbarPlacement {
    case automatic
    case navigationBar
    case tabBar
    case bottomBar

    @available(iOS 16.0, *)
    var native: ToolbarPlacement {
        switch self {
        case .automatic: return .automatic
        case .navigationBar: return .navigationBar
        case .tabBar: return .tabBar
        case .bottomBar: return .bottomBar
        }
    }
}

// MARK: - toolbarBackground

extension View {
    /// `toolbarBackground(_:for:)` (iOS 16) — no-op on iOS 15.
    ///
    /// On 15 the navigation bar keeps the system default chrome. The 16+ path
    /// is byte-for-byte the original modifier, so nothing changes on the
    /// platforms this app actually ships to today.
    @ViewBuilder
    func compatToolbarBackground<S: ShapeStyle>(
        _ style: S,
        for placement: CompatToolbarPlacement
    ) -> some View {
        if #available(iOS 16.0, *) {
            self.toolbarBackground(style, for: placement.native)
        } else {
            self
        }
    }

    /// `toolbarBackground(_:for:)` (iOS 16) with the `Visibility` argument.
    @ViewBuilder
    func compatToolbarBackground(
        _ visibility: Compat14Visibility,
        for placement: CompatToolbarPlacement
    ) -> some View {
        if #available(iOS 16.0, *) {
            self.toolbarBackground(visibility.nativeVisibility, for: placement.native)
        } else {
            self
        }
    }

    /// `toolbarBackgroundVisibility(_:for:)` (iOS 26) — the newer spelling of
    /// `toolbarBackground`, used by the Liquid Glass nav bar. Availability is
    /// handled here so call sites do not need their own ladder; below 26 the
    /// iOS 16 `toolbarBackground(_:for:)` call is the same declaration.
    @ViewBuilder
    func compatToolbarBackgroundVisibility(
        _ visibility: Compat14Visibility,
        for placement: CompatToolbarPlacement
    ) -> some View {
        if #available(iOS 26.0, *) {
            self.toolbarBackgroundVisibility(visibility.nativeVisibility, for: placement.native)
        } else if #available(iOS 16.0, *) {
            self.toolbarBackground(visibility.nativeVisibility, for: placement.native)
        } else {
            self
        }
    }
}

// MARK: - toolbar(_:for:)

extension View {
    /// `toolbar(_:for:)` (iOS 16) — no-op on iOS 15 and older.
    ///
    /// The modifier sets the visibility of one bar (`Visibility` + a
    /// `ToolbarPlacement`). Neither the `for:` label nor `Visibility` parse
    /// against a 14.0 deployment target, so both arguments are the compat
    /// stand-ins. Below 16 the bar keeps whatever visibility SwiftUI computes,
    /// which is the pre-16 status quo at every call site here (all three pin
    /// `.visible` on a NavigationStack root, or toggle it while a sheet is up).
    @ViewBuilder
    func compatToolbar(
        _ visibility: Compat14Visibility,
        for placement: CompatToolbarPlacement
    ) -> some View {
        if #available(iOS 16.0, *) {
            self.toolbar(visibility.nativeVisibility, for: placement.native)
        } else {
            self
        }
    }
}

// MARK: - scrollIndicators

/// Stand-in for iOS 16's `ScrollIndicatorVisibility`.
enum CompatScrollIndicatorVisibility {
    case automatic
    case visible
    case hidden

    @available(iOS 16.0, *)
    var native: ScrollIndicatorVisibility {
        switch self {
        case .automatic: return .automatic
        case .visible: return .visible
        case .hidden: return .hidden
        }
    }
}

extension View {
    /// `scrollIndicators(_:)` (iOS 16) — the closest iOS 15 analogue is the
    /// UIKit-backed `UITableView.appearance()` switch, which is process-global
    /// and would change unrelated lists, so 15 keeps the system default.
    @ViewBuilder
    func compatScrollIndicators(_ visibility: CompatScrollIndicatorVisibility) -> some View {
        if #available(iOS 16.0, *) {
            self.scrollIndicators(visibility.native)
        } else {
            self
        }
    }
}

// MARK: - List / scroll behaviours introduced in iOS 16

extension View {
    /// `scrollContentBackground(_:)` (iOS 16) — no-op on iOS 15.
    ///
    /// On 15 a `List`/`Form` always paints its grouped background; the views
    /// that hide it (Settings forms sitting on a custom background) keep the
    /// system background instead. Cosmetic only.
    @ViewBuilder
    func compatScrollContentBackground(_ visibility: Compat14Visibility) -> some View {
        if #available(iOS 16.0, *) {
            self.scrollContentBackground(visibility.nativeVisibility)
        } else {
            self
        }
    }

    /// `scrollDismissesKeyboard(_:)` (iOS 16) — no-op on iOS 15, where the
    /// system default (`.automatic`) applies.
    @ViewBuilder
    func compatScrollDismissesKeyboard(_ mode: ScrollDismissesKeyboardModeCompat) -> some View {
        if #available(iOS 16.0, *) {
            self.scrollDismissesKeyboard(mode.native)
        } else {
            self
        }
    }
}

/// Stand-in for iOS 16's `ScrollDismissesKeyboardMode`.
enum ScrollDismissesKeyboardModeCompat {
    case automatic
    case immediately
    case interactively
    case never

    @available(iOS 16.0, *)
    var native: ScrollDismissesKeyboardMode {
        switch self {
        case .automatic: return .automatic
        case .immediately: return .immediately
        case .interactively: return .interactively
        case .never: return .never
        }
    }
}

// MARK: - Visibility bridge
//
// `Visibility` itself is iOS 15 (`presentationDragIndicator`/`toolbarBackground`/
// `scrollContentBackground` all take it as their argument on 16+). It therefore
// cannot appear in a signature that has to type-check on a 14.0 deployment
// target, so those parameters take `Compat14Visibility` (defined in
// Compat14/Compat14UI.swift) and map under `#available`.
extension Compat14Visibility {
    @available(iOS 15.0, *)
    var nativeVisibility: Visibility {
        switch self {
        case .automatic: return .automatic
        case .visible: return .visible
        case .hidden: return .hidden
        }
    }
}
