//
//  SessionTelemetryBar.swift
//  Minis - chat page (AIChatView)
//
//  SessionTelemetryBar: the one-line status strip under the composer showing
//  this session's cumulative tokens, its provider-reported cache hit and how
//  much of the context window is in use.
//
//  Map of the AIChatView files: AIChatView/AIChatView.swift.
//

import SwiftUI

/// [T-ios-composer-telemetry] A dashboard strip in the DSH idiom: a single
/// hairline row of monospaced `label value` pairs separated by faint dots,
/// pinned under the composer where a status line belongs.
///
/// Deliberately dumb: it renders exactly the reading it is handed, so the
/// "which session / is this number real" decisions live in
/// `SessionTelemetry.make` (pure, tested) and not in a view body. The caller
/// only renders it when a reading exists, so an empty session shows nothing
/// instead of a row of zeroes.
///
/// Nothing here is persisted or cached: every render recomputes from the view
/// model's current session, which is what makes switching sessions replace the
/// figures instead of carrying them over.
struct SessionTelemetryBar: View {
    let telemetry: SessionTelemetry

    /// Opens the Session Token Usage sheet. Optional so the strip also works
    /// as a plain readout (previews, tests).
    var onOpenDetails: (() -> Void)?

    var body: some View {
        labelled(content)
    }

    /// The strip either is a button (details reachable from the dashboard) or a
    /// readout; VoiceOver gets ONE element with a sentence either way, because
    /// three loose number fragments read as noise.
    @ViewBuilder
    private func labelled<Content: View>(_ content: Content) -> some View {
        let element = content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: AppLocalized("Session Token Usage")))
            .accessibilityValue(Text(verbatim: spokenValue))
        if onOpenDetails == nil {
            element
        } else {
            element
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(Text(verbatim: AppLocalized(
                    "Shows how this session's tokens and context were used",
                    comment: "VoiceOver hint for the composer telemetry strip")))
        }
    }

    @ViewBuilder
    private var content: some View {
        if let onOpenDetails {
            Button(action: onOpenDetails) { strip }
                .buttonStyle(.plain)
        } else {
            strip
        }
    }

    private var strip: some View {
        HStack(spacing: 0) {
            segment(LKey("Tokens"), SessionTelemetry.compact(telemetry.totalTokens),
                    tint: ChatColors.secondaryText)
            if let hit = telemetry.cacheHitPercent {
                dot
                segment(LKey("Cache"), String(format: "%.0f%%", hit),
                        tint: ChatColors.secondaryText)
            }
            if let context = telemetry.context {
                dot
                segment(LKey("Context"), "\(context.percent)%", tint: tint(for: context))
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .padding(.horizontal, 26)
        .padding(.top, 1)
        .padding(.bottom, 5)
    }

    /// One `label value` pair. The label is localized; the figure is verbatim
    /// because it is already formatted (locale-aware number formatting would
    /// re-render "12.3K" as "12,3K" while the sheet beside it says "12.3K").
    private func segment(_ label: LocalizedStringKey, _ value: String, tint: Color) -> Text {
        Text(label).foregroundColor(ChatColors.tertiaryText)
            + Text(verbatim: " " + value).foregroundColor(tint)
    }

    private var dot: some View {
        Text(verbatim: " · ")
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundColor(ChatColors.tertiaryText.opacity(0.6))
    }

    /// Same pressure thresholds as the composer glow (`ContextUsage`), so the
    /// number and the light around the box agree.
    private func tint(for context: SessionTelemetry.Context) -> Color {
        if context.fraction >= ContextUsage.criticalFraction { return .red }
        if context.fraction >= ContextUsage.warningFraction { return .orange }
        return ChatColors.secondaryText
    }

    /// Full-sentence value for VoiceOver: the same figures, but readable.
    private var spokenValue: String {
        var parts: [String] = [
            String(format: AppLocalized("%@ tokens", comment: "VoiceOver: session token total"),
                   "\(telemetry.totalTokens)")
        ]
        if let hit = telemetry.cacheHitPercent {
            parts.append(String(format: AppLocalized("cache hit %@", comment: "VoiceOver: provider cache hit share"),
                                String(format: "%.0f%%", hit)))
        }
        if let context = telemetry.context {
            parts.append(String(format: AppLocalized("context %@ used", comment: "VoiceOver: context window occupancy"),
                                String(format: "%d%%", context.percent)))
        }
        return parts.joined(separator: ", ")
    }
}
