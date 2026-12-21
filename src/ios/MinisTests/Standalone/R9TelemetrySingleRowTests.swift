#!/usr/bin/env swift
// [T-ios-composer-telemetry-r9] Source-contract checks for the compact,
// always-single-row composer telemetry bar. No SwiftUI runtime is required.
// Run: swift R9TelemetrySingleRowTests.swift
import Foundation

let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let barPath = "Views/Chat/AIChatView/Composer/SessionTelemetryBar.swift"
let bar = (try? String(contentsOf: root.appendingPathComponent(barPath), encoding: .utf8)) ?? ""
var failures = 0

func check(_ label: String, _ value: Bool) {
    print(value ? "PASS \(label)" : "FAIL \(label)")
    if !value { failures += 1 }
}

func position(of needle: String) -> String.Index? { bar.range(of: needle)?.lowerBound }

// The old adaptive/two-row fallback is prohibited, including its helper name.
check("no ViewThatFits fallback", !bar.contains("ViewThatFits"))
check("no stacked dashboard helper", !bar.contains("stackedDashboard"))
check("no vertical stack row fallback", !bar.contains("VStack"))
check("dashboard uses one horizontal stack", bar.contains("private var dashboard: some View {\n        HStack(spacing: 3)"))

// The compact icons are decorative. They must not replace the full spoken
// labels, and every metric keeps its established order.
let order = [
    "Segment(id: \"tokens\"",
    "if let hit = telemetry.cacheHitPercent",
    "if let context = telemetry.context",
    "if let speed = telemetry.outputTokensPerSecond",
    "if let firstToken = telemetry.firstTokenLatency",
]
let positions = order.compactMap { position(of: $0) }
check("five metric segments stay in Tokens/Cache/Context/Output/First Token order",
      positions.count == order.count
      && zip(positions, positions.dropFirst()).allSatisfy { pair in pair.0 < pair.1 })
check("Tokens is unconditional inside an existing reading",
      bar.contains("var parts: [Segment] = [\n            Segment(id: \"tokens\""))
check("Cache is omitted when its optional provider value is absent",
      bar.contains("if let hit = telemetry.cacheHitPercent")
      && bar.contains("id: \"cache\""))
check("Context is omitted when its optional report is absent",
      bar.contains("if let context = telemetry.context")
      && bar.contains("id: \"context\""))
check("Output is omitted when no speed was measured",
      bar.contains("if let speed = telemetry.outputTokensPerSecond")
      && bar.contains("id: \"output\""))
check("First Token is omitted when no latency was measured",
      bar.contains("if let firstToken = telemetry.firstTokenLatency")
      && bar.contains("id: \"firstToken\""))

// Token-only plus latency-only data still retains the Tokens segment.
check("Tokens plus First Token remain available without usage counters",
       bar.contains("Segment(id: \"tokens\"")
       && bar.contains("Segment(id: \"firstToken\", symbol: \"timer\""))
check("token total uses cylinder database symbol without tok suffix",
       bar.contains("symbol: \"cylinder.split.1x2\"")
       && bar.contains("SessionTelemetry.compact(telemetry.totalTokens)")
       && !bar.contains("SessionTelemetry.compact(telemetry.totalTokens) + \" tok\""))
// [2026-12-21 device finding] The ring must not carry an implicit `.animation`:
// it animated the layout move and made the context gauge drift/ghost against the
// four neighbouring icons during the keyboard transition. Trim/rotation stay.
let ringSource = String(bar[bar.range(of: "private struct ContextUsageRing")!.lowerBound...])
check("context segment uses compact dynamic ring and percent label without implicit layout animation",
      bar.contains("ContextUsageRing(fraction: context.fraction")
      && bar.contains(".trim(from: 0, to: min(1, max(0, fraction)))")
      && bar.contains(".rotationEffect(.degrees(-90))")
      && !ringSource.contains(".animation("))
check("ring center displays compact count in a box matched to the shared icon size",
       bar.contains("Text(\"\\(max(0, compactionCount))\")")
       && bar.contains(".frame(width: TelemetryMetrics.ringDiameter, height: TelemetryMetrics.ringDiameter)")
       && bar.contains(".frame(width: TelemetryMetrics.iconSize, height: TelemetryMetrics.iconSize)"))

// Compact visual treatment must scale on constrained widths and never wrap.
check("the strip and dashboard both limit to one line",
      bar.contains(".lineLimit(1)"))
check("the strip scales down to the compact floor",
      bar.contains(".minimumScaleFactor(0.7)"))
check("the strip has a fixed vertical size instead of a second row",
      bar.contains(".fixedSize(horizontal: false, vertical: true)"))
check("decorative symbols are accessibility-hidden",
      bar.contains("Image(systemName: CompatSymbol.resolve(segment.symbol))")
      && bar.contains(".accessibilityHidden(true)"))

for label in ["%@ tokens", "cache hit %@", "context %@ used", "compacted %d times", "Output %@ tok/s", "First token %@"] {
    check("VoiceOver keeps full phrase: \(label)", bar.contains("AppLocalized(\"\(label)\""))
}
check("the VoiceOver sentence joins all present readings",
      bar.contains("return parts.joined(separator: \", \")"))

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
