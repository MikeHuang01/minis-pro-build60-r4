//
//  SessionTelemetryBar.swift
//  Minis - chat page (AIChatView)
//
//  SessionTelemetryBar: the one-line status strip under the composer showing
//  this session's cumulative tokens, its provider-reported cache hit, how much
//  of the context window is in use and how fast output has been streaming.
//
//  Map of the AIChatView files: AIChatView/AIChatView.swift.
//

import SwiftUI

/// [T-ios-composer-telemetry] A dashboard strip in the DSH idiom: a single
/// hairline row of monospaced `label value` pairs separated by faint dots,
/// centred under the composer where a status line belongs (it used to hug the
/// leading edge, which made it read like a caption on the input field).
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
    /// four loose number fragments read as noise.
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
            // [T-ios-composer-telemetry-speed] Centre the dashboard under the
            // composer. It used to hug the leading edge behind a trailing
            // Spacer; as a status line it belongs on the composer's own axis,
            // and the balanced Spacers keep it centred at every width.
            Spacer(minLength: 0)
            dashboard
            Spacer(minLength: 0)
        }
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .lineLimit(1)
        // The whole strip is ONE Text, so a narrow phone scales every figure
        // together instead of truncating the last one (which is the speed).
        // 0.8 is the floor: below that the 10 pt monospaced digits stop being
        // legible. The four segments fit a 375 pt phone at nearly full size, so
        // the floor only engages on genuinely narrow layouts.
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 20)
        .padding(.top, 1)
        .padding(.bottom, 5)
    }

    /// Token · cache · context · output speed, as a single attributable string.
    /// Every optional segment appears only when the session actually has that
    /// figure, exactly like `SessionTelemetry` decides it.
    private var dashboard: Text {
        var parts: [Text] = [
            pair(LKey("Tokens"), SessionTelemetry.compact(telemetry.totalTokens),
                 tint: ChatColors.secondaryText)
        ]
        if let hit = telemetry.cacheHitPercent {
            parts.append(pair(LKey("Cache"), String(format: "%.0f%%", hit),
                              tint: ChatColors.secondaryText))
        }
        if let context = telemetry.context {
            parts.append(pair(LKey("Context"), "\(context.percent)%", tint: tint(for: context)))
        }
        if let speed = telemetry.outputTokensPerSecond {
            parts.append(pair(LKey("Output"), Self.speed(speed), tint: ChatColors.secondaryText))
        }
        var text = Text(verbatim: "")
        for (index, part) in parts.enumerated() {
            if index > 0 {
                text = text + Text(verbatim: " · ")
                    .foregroundColor(ChatColors.tertiaryText.opacity(0.6))
            }
            text = text + part
        }
        return text
    }

    /// One `label value` pair. The label is localized; the figure is verbatim
    /// because it is already formatted (locale-aware number formatting would
    /// re-render "12.3K" as "12,3K" while the sheet beside it says "12.3K").
    private func pair(_ label: LocalizedStringKey, _ value: String, tint: Color) -> Text {
        Text(label).foregroundColor(ChatColors.tertiaryText)
            + Text(verbatim: " " + value).foregroundColor(tint)
    }

    /// "32.5 tok/s" — one decimal, the same figure and unit the usage sheet's
    /// "Output Speed" row prints, so the strip and the sheet never disagree.
    static func speed(_ value: Double) -> String {
        String(format: "%.1f tok/s", value)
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
        if let speed = telemetry.outputTokensPerSecond {
            parts.append(String(format: AppLocalized("Output %@ tok/s", comment: "VoiceOver: output streaming speed"),
                                String(format: "%.1f", speed)))
        }
        return parts.joined(separator: ", ")
    }
}
