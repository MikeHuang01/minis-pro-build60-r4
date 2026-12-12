//
//  CompatNavigation.swift
//  Minis
//
//  iOS 15 compatibility layer — navigation containers.
//
//  `NavigationStack` is iOS 16.0+. On a 15.0 deployment target every unguarded
//  use is a hard compile error, and the structural behaviour (one column, back
//  button = pop) has to keep working on iOS 15. The shims here are deliberately
//  thin:
//
//    iOS 16+  -> the real NavigationStack / NavigationLink(value:)
//    iOS 15   -> NavigationView + .stack (single column), or a plain
//                NavigationLink(destination:) for the value-driven push.
//
//  Everything in this file is `#if canImport(SwiftUI)`-free: the app only ever
//  builds against an SDK that has SwiftUI, and availability is expressed with
//  `if #available` so the body still type-checks on both paths.
//

import SwiftUI

// MARK: - NavigationStack

/// Drop-in `NavigationStack` replacement.
///
/// Usage is identical to `NavigationStack` minus the `path:` binding (the
/// programmatic-path form is iOS 16 only and is confined to ContentView, which
/// keeps an explicit `#available` split so the 16+ path logic is untouched).
struct CompatNavigationStack<Content: View>: View {
    private let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    @ViewBuilder
    var body: some View {
        if #available(iOS 16.0, *) {
            NavigationStack {
                content()
            }
        } else {
            // iOS 15: NavigationView with the stack style is the closest
            // equivalent — one column, push/pop, system back button.
            NavigationView {
                content()
            }
            .navigationViewStyle(.stack)
        }
    }
}

// MARK: - Value-driven links

/// `NavigationLink(value:)` replacement.
///
/// iOS 16 resolves `value` through a `navigationDestination(for:)` installed by
/// the enclosing stack. iOS 15 has no such mechanism, so the caller supplies
/// the destination that the 16+ stack would have built — that keeps the row
/// tappable on 15 instead of silently doing nothing.
///
/// - Note: on iOS 16+ `destination` is unused (never evaluated eagerly: it is a
///   `@ViewBuilder` closure evaluated only by the 15 branch).
struct CompatValueNavigationLink<Value: Hashable, Destination: View, Label: View>: View {
    let value: Value
    private let destination: () -> Destination
    private let label: () -> Label

    init(value: Value,
         @ViewBuilder destination: @escaping () -> Destination,
         @ViewBuilder label: @escaping () -> Label) {
        self.value = value
        self.destination = destination
        self.label = label
    }

    @ViewBuilder
    var body: some View {
        if #available(iOS 16.0, *) {
            NavigationLink(value: value) {
                label()
            }
        } else {
            NavigationLink(destination: destination()) {
                label()
            }
        }
    }
}

/// `navigationDestination(for:destination:)` replacement.
///
/// On iOS 15 the modifier is a no-op: navigation there goes through the
/// `NavigationLink(destination:)` fallback of `CompatValueNavigationLink`.
extension View {
    @ViewBuilder
    func compatNavigationDestination<D: Hashable, C: View>(
        for data: D.Type,
        @ViewBuilder destination: @escaping (D) -> C
    ) -> some View {
        if #available(iOS 16.0, *) {
            self.navigationDestination(for: data, destination: destination)
        } else {
            // iOS 15 has no value-based destination registration.
            self
        }
    }
}
