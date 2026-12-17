//
//  ThinkingStrengthButton.swift
//  Minis - chat page (AIChatView)
//
//  ThinkingStrengthButton: the composer's thinking-strength control — the
//  capsule that sits beside the "/" button and lets the level be changed
//  without opening the slash menu, the model sheet or Settings.
//
//  Map of the AIChatView files: AIChatView/AIChatView.swift.
//

import SwiftUI

/// [T-composer-thinking-strength] Thinking strength, reachable from the input
/// bar itself.
///
/// Before this, the level lived in three places, none of them "beside the
/// composer": the `/thinking` row (needs the slash menu to be opened first),
/// the model capsule (only in the Claude composer appearance) and the
/// navigation-title pill (display only on some models). The user asked for it
/// next to the "/" button, adjustable — this is that control.
///
/// Design constraints it respects:
///
///  * **Data-driven levels.** The menu is built from `levels`, which the caller
///    reads from the model entry (`selectableThinkingLevels`). A model that
///    declares only `high`/`max` gets exactly those two + Off; nothing is
///    invented here.
///  * **No keyboard involvement.** The control never touches the first
///    responder: no `@FocusState`, no dismissal, no `inputFocused` write. A
///    `Menu` on iOS 17+ and a confirmation dialog below that both present
///    without taking the keyboard away, which is what keeps typing and the
///    slash menu's key handling (`return`/up/down/tab) untouched.
///  * **No second source of truth.** Selecting a level calls `onSelect`, which
///    is `vm.setThinkingLevel` — the same entry the slash row and the model
///    sheet use, so clamping, persistence and the "user opted into reasoning"
///    override all keep working through one path.
///  * **Honest when unsupported.** A model that cannot reason shows the
///    capsule dimmed with the reason in its accessibility value/hint instead of
///    offering levels that would snap back to Off.
struct ThinkingStrengthButton: View {
    /// Selectable tiers, cheapest first. Off is added by this view.
    let levels: [ThinkingLevel]
    /// The level in effect for this session (already clamped by the view model).
    let current: ThinkingLevel
    /// Whether the current model may reason at all.
    let supported: Bool
    /// Applies a level.
    let onSelect: (ThinkingLevel) -> Void

    @State private var showLevels = false

    /// Off first, then every tier the model declares. A model never offers Off
    /// twice, and a level list without "off" would leave thinking on.
    private var options: [ThinkingLevel] {
        [ThinkingLevel.off] + levels.filter { $0 != .off }
    }

    private var isActive: Bool { supported && current.isEnabled }

    var body: some View {
        if levels.isEmpty && !supported {
            EmptyView()
        } else if #available(iOS 17.0, *) {
            // iOS 17: a real Menu. (iOS 16's Menu mis-aligns inside an HStack
            // beside other controls — the same bug the attachment button works
            // around — and below 17 a confirmation dialog is the correct
            // legacy affordance.)
            Menu {
                levelButtons
            } label: {
                capsule
            }
            .disabled(!supported)
            .accessibilityLabel(Text(LKey("Thinking", comment: "Composer thinking-strength control")))
            .accessibilityValue(Text(verbatim: accessibilityValue))
            .accessibilityHint(Text(verbatim: accessibilityHint))
        } else {
            Button {
                showLevels = true
            } label: {
                capsule
            }
            .buttonStyle(.plain)
            .disabled(!supported)
            .accessibilityLabel(Text(LKey("Thinking", comment: "Composer thinking-strength control")))
            .accessibilityValue(Text(verbatim: accessibilityValue))
            .accessibilityHint(Text(verbatim: accessibilityHint))
            .compatConfirmationDialog(
                AppLocalized("Thinking", comment: "Composer thinking-strength control"),
                isPresented: $showLevels,
                titleVisibility: .visible,
                message: supported ? nil : AppLocalized("Not supported by current model")
            ) {
                // A real `for` loop, not `.map`: CompatAlertBuilder collects
                // each iteration's CompatAlertAction through buildArray, and
                // has no expression overload for an array.
                for level in options {
                    CompatAlertAction(level.displayName, role: .default) {
                        guard supported else { return }
                        onSelect(level)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var levelButtons: some View {
        ForEach(options, id: \.self) { level in
            Button {
                onSelect(level)
            } label: {
                if level == current {
                    Label(level.displayName, systemImage: CompatSymbol.resolve("checkmark"))
                } else {
                    Text(level.displayName)
                }
            }
        }
    }

    /// The capsule: thinking glyph + the level's own short name.
    ///
    /// The glyph is decorative — the level name beside it is the state, and the
    /// accessibility value below states it in words — so it is hidden from
    /// VoiceOver rather than announced as "thinking icon".
    private var capsule: some View {
        HStack(spacing: 4) {
            Image("ThinkingIcon")
                .resizable()
                .frame(width: 13, height: 13)
                .accessibilityHidden(true)
            Text(current.displayName)
                .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                // No `.fixedSize()`: a long localized level name must shrink or
                // truncate inside the capsule, not push the row past the
                // capsule's own frame on a narrow phone.
                .truncationMode(.tail)
        }
        .foregroundColor(capsuleForeground)
        .padding(.horizontal, 9)
        .frame(height: 34)
        .frame(maxWidth: 96)
        .background(Capsule().fill(capsuleBackground))
        .overlay(Capsule().stroke(capsuleBorder, lineWidth: 0.5))
        .contentShape(Capsule())
        .opacity(supported ? 1 : 0.55)
    }

    private var capsuleForeground: Color {
        guard supported else { return ChatColors.tertiaryText }
        return isActive ? Color.accentColor : ChatColors.secondaryText
    }

    private var capsuleBackground: Color {
        isActive ? Color.accentColor.opacity(0.14) : ChatColors.inputIconBg
    }

    private var capsuleBorder: Color {
        isActive ? Color.accentColor.opacity(0.35) : ChatColors.inputIconBorder
    }

    private var accessibilityValue: String {
        guard supported else { return AppLocalized("Not supported by current model") }
        return current.displayName
    }

    private var accessibilityHint: String {
        supported
            ? AppLocalized("Sets how hard the model thinks before answering",
                           comment: "VoiceOver hint for the composer thinking-strength control")
            : AppLocalized("Not supported by current model")
    }
}
