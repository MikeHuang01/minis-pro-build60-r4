#!/usr/bin/env swift
// [T-ios-composer-telemetry-r15] Source-contract guard for the composer
// telemetry gauge's animation behaviour. No SwiftUI runtime is required.
//
// 2026-12-21 device finding (screen recording, keyboard transition):
// `ContextUsageRing`'s outer HStack carried `.animation(.easeOut(duration: 0.25))`.
// An implicit animation on a container animates *every* animatable change in the
// subtree — including layout/frame moves — so while the keyboard opened the ring
// + percent label visibly lagged/drifted/ghosted for ~0.25s, whereas the four
// neighbouring SF Symbol icons (no animation) snapped instantly with the layout.
//
// Contract pinned here:
//   * the context gauge moves and appears in lock-step with its neighbours,
//   * no implicit `.animation` lives anywhere inside `ContextUsageRing`,
//   * the decorative ring geometry (18pt box, trim, -90° rotation, centre count)
//     is unchanged,
//   * and we did NOT compensate by adding animation to the neighbours.
//
// Run: swift R15TelemetryAnimationTests.swift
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

// Isolate the ContextUsageRing source so a stray `.animation` elsewhere in the
// file (there is none, but be strict) cannot mask a regression in the ring.
let ringStart = bar.range(of: "private struct ContextUsageRing")
let ringSource: String = ringStart.map { String(bar[$0.lowerBound...]) } ?? ""

check("the context ring source is present", !ringSource.isEmpty)

// Core anti-regression: no implicit animation in the ring/subtree.
check("ContextUsageRing carries no implicit .animation",
      !ringSource.contains(".animation("))
check("the old .easeOut(duration: 0.25) ring animation is gone",
      !ringSource.contains(".easeOut(duration: 0.25)"))
check("the whole telemetry bar has no leftover .easeOut(duration: 0.25)",
      !bar.contains(".easeOut(duration: 0.25)"))

// Geometry / semantics that must stay identical (the fix only removes the
// animation, it must not change visuals or meaning).
check("ring draws 16pt inside an 18pt square slot",
       ringSource.contains(".frame(width: TelemetryMetrics.ringDiameter, height: TelemetryMetrics.ringDiameter)")
       && ringSource.contains(".frame(width: TelemetryMetrics.iconSize, height: TelemetryMetrics.iconSize)"))
check("ring keeps a fractional trim",
      ringSource.contains(".trim(from: 0, to: min(1, max(0, fraction)))"))
check("ring keeps the top-origin rotation",
      ringSource.contains(".rotationEffect(.degrees(-90))"))
check("ring keeps the compaction count in its centre",
      ringSource.contains("Text(\"\\(max(0, compactionCount))\")"))
check("ring keeps the percent label beside it",
      ringSource.contains("Text(\"\\(percent)%\")"))
check("ring still scales a fixed vertical size instead of wrapping",
      ringSource.contains(".fixedSize(horizontal: false, vertical: true)"))

// We must not "fix" the mismatch by animating the neighbouring icons instead:
// the telemetry bar file should contain no `.animation(` at all after the fix.
check("neither the ring nor the neighbouring icons carry an implicit animation",
      !bar.contains(".animation("))
check("the ring is still wired with the session's context fraction/percent",
      bar.contains("ContextUsageRing(fraction: context.fraction")
      && bar.contains("percent: context.percent"))

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
