//
//  SessionTelemetryBar.swift
//  Minis - chat page (AIChatView)
//
//  SessionTelemetryBar: the status strip under the composer showing this
//  session's cumulative tokens, its provider-reported cache hit, how much of
//  the context window is in use, how fast output has been streaming and the
//  measured time to first token for the latest user turn.
//
//  Map of the AIChatView files: AIChatView/AIChatView.swift.
//

import SwiftUI

/// [T-ios-composer-telemetry] A dashboard strip in the DSH idiom: hairline
/// rows of monospaced `label value` pairs separated by faint dots, centred
/// under the composer where a status line belongs (it used to hug the leading
/// edge, which made it read like a caption on the input field). On narrow
/// phones it wraps into two rows instead of truncating a figure.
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
        // [T-ios-composer-telemetry-ttft] With the fifth segment (First Token)
        // the full single-line strip no longer fits a 375 pt phone, so
        // `dashboard` picks a two-row layout there instead of shrinking or
        // truncating anything. 0.8 remains the scale floor for the rare case
        // where even one row of the stacked layout is too wide: below that the
        // 10 pt monospaced digits stop being legible.
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 20)
        .padding(.top, 1)
        .padding(.bottom, 5)
    }

    /// [T-ios-composer-telemetry-ttft] Adaptive dashboard. On iOS 16+ a single
    /// line is preferred; when its full width does not fit, `ViewThatFits`
    /// selects the two-row layout so every reading stays legible and whole.
    /// `ViewThatFits` is iOS 16-only while the app still builds for iOS 14, so
    /// older systems take the two-row layout unconditionally (also unclipped).
    @ViewBuilder
    private var dashboard: some View {
        if #available(iOS 16.0, *) {
            ViewThatFits(in: .horizontal) {
                // fixedSize makes the fit test use the full ideal width: the
                // single-line branch must fit completely or lose to two rows,
                // never squeeze or truncate just to stay on one line.
                singleLineDashboard
                    .fixedSize(horizontal: true, vertical: false)
                stackedDashboard
            }
        } else {
            stackedDashboard
        }
    }

    /// Token · cache · context · output speed · first token, as ONE attributable
    /// `Text` for wide layouts.
    private var singleLineDashboard: Text {
        joined(allParts)
    }

    /// Narrow-screen layout: usage figures on the first row, streaming speed
    /// and first-token latency on the second. Same segments, same order, same
    /// monospaced style — only the line break differs.
    private var stackedDashboard: some View {
        VStack(spacing: 1) {
            joined(usageParts)
            if !timingParts.isEmpty {
                joined(timingParts)
            }
        }
    }

    /// Tokens · cache · context — this session's cumulative usage. Unchanged
    /// meaning and order; every optional segment appears only when the session
    /// actually has that figure, exactly like `SessionTelemetry` decides it.
    private var usageParts: [Text] {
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
        return parts
    }

    /// Output speed · first token — streaming speed (this session's cumulative
    /// measurement) followed by the latest turn's measured time to first token.
    private var timingParts: [Text] {
        var parts: [Text] = []
        if let speed = telemetry.outputTokensPerSecond {
            parts.append(pair(LKey("Output"), Self.speed(speed), tint: ChatColors.secondaryText))
        }
        // [T-ios-composer-telemetry-ttft] Measured value only. nil (new turn in
        // flight, failed/cancelled before output, reloaded history) omits the
        // whole segment instead of printing a fake "0ms"/"0.0s".
        if let firstToken = telemetry.firstTokenLatency {
            parts.append(pair(LKey("First Token"), SessionTelemetry.latency(firstToken),
                              tint: ChatColors.secondaryText))
        }
        return parts
    }

    private var allParts: [Text] {
        usageParts + timingParts
    }

    /// Joins segments with the existing faint dot separator into one `Text`
    /// (one accessibility/scale unit per row).
    private func joined(_ parts: [Text]) -> Text {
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
        if let firstToken = telemetry.firstTokenLatency {
            parts.append(String(format: AppLocalized("First token %@", comment: "VoiceOver: time to first token for the latest turn"),
                                SessionTelemetry.latency(firstToken)))
        }
        return parts.joined(separator: ", ")
    }
}
