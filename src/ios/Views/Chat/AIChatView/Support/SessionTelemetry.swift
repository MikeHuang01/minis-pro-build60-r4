//
//  SessionTelemetry.swift
//  Minis - chat page (AIChatView)
//
//  SessionTelemetry: the figures behind the composer's telemetry strip — the
//  CURRENT session's cumulative tokens, its cache-hit share, how full the
//  context window is, how fast it has been streaming output and how long the
//  latest user turn waited for its first real output token.
//
//  Map of the AIChatView files: AIChatView/AIChatView.swift.
//

import Foundation

/// [T-ios-composer-telemetry] One immutable reading of this session's usage,
/// for the compact strip under the composer.
///
/// Why a value type instead of three computed properties on the view model:
///
///  * **It belongs to ONE session.** Every reading carries the session id it
///    was taken for, and `make` refuses to produce one without a session id.
///    A strip that outlived its session was the failure mode to avoid — the
///    old figures cannot be shown against a different conversation, because
///    there is no reading to show (the bar renders nothing instead).
///  * **Missing usage stays missing.** `context` is optional and only exists
///    when the provider actually reported a context size AND the model has a
///    known window; an unlucky provider then hides that segment instead of
///    printing a fabricated "0%". The same rule kills an all-zero reading: a
///    brand-new session shows no strip at all.
///  * **It is pure.** No defaults, no I/O, no MainActor: the arithmetic that
///    makes these numbers honest is testable on its own
///    (MinisTests/Standalone/SessionTelemetryTests.swift).
///
/// Sources (all already session-scoped, none invented here):
///  * token totals — `AIChatViewModel.sessionTokenStats`, the accumulators the
///    Session Token Usage sheet shows, rebuilt from the database on every
///    session load and zeroed before it (AIChatViewModel+Persistence).
///  * cache read / write — same accumulators, i.e. the provider's own `usage`
///    fields from each API call. "Cache hit" is therefore a PROVIDER-reported
///    figure, not an estimate: cacheRead over the input the provider billed
///    for (input + cacheRead + cacheWrite), the same denominator the sheet's
///    "Cache Hit Rate" row uses.
///  * context — `AIChatViewModel.contextUsage`, built from the newest
///    outbound usage report (prompt + cache read + cache creation of the last
///    API call) against the model's own window.
///  * output speed — `AIChatViewModel.sessionOutputTokensPerSecond`, which is
///    this session's cumulative output tokens over its cumulative streaming
///    time (`sessionStreamOutputTokens` / `sessionStreamDuration`). Those
///    counters live on the session's own view model (the cache keeps one vm per
///    session id), are never persisted and start at zero, so the speed
///    describes ONE conversation — a reopened session simply has no speed until
///    it streams again in this launch. It is a provider-independent measurement
///    of what actually arrived; when nothing has streamed yet the figure does
///    not exist (nil) instead of reading "0".
///  * [T-ios-composer-telemetry-ttft] first-token latency —
///    `AIChatViewModel.sessionFirstTokenLatency`: wall-clock seconds from the
///    first model request of the latest user turn being sent (the first
///    `iterationStreamStart`) to the first event of that turn that actually
///    carries model output. It is a single latest-turn measurement, not a
///    cumulative average: it is cleared when a new user turn starts or the
///    session reloads, is recorded through retries/fallbacks from the original
///    turn start, is not reset by later tool iterations, and stays nil when the
///    turn was cancelled/failed before any real output was observed. Missing
///    stays missing instead of printing a fabricated "0ms".
struct SessionTelemetry: Equatable {
    /// Context-window occupancy, mirroring `ContextUsage`: both sides must be
    /// known (> 0) or the segment does not exist.
    struct Context: Equatable {
        let usedTokens: Int
        let windowTokens: Int

        var fraction: Double {
            windowTokens > 0 ? Double(usedTokens) / Double(windowTokens) : 0
        }

        /// Whole percent, clamped: a provider may report slightly more than the
        /// window it also reports (rounding on its side), and "103%" in a
        /// status strip reads as a bug rather than as pressure.
        var percent: Int {
            min(100, max(0, Int((fraction * 100).rounded())))
        }
    }

    /// The session this reading belongs to. Never empty — see `make`.
    let sessionId: String
    /// Cumulative input tokens EXCLUDING cache (provider `usage`).
    let inputTokens: Int
    /// Cumulative output tokens (provider `usage`).
    let outputTokens: Int
    /// Cumulative cache-READ tokens: the part of the input the provider served
    /// from its prompt cache. This is the "cache hit" numerator.
    let cacheReadTokens: Int
    /// Cumulative cache-WRITE (creation) tokens.
    let cacheWriteTokens: Int
    /// Context-window occupancy, or nil when either side is unknown.
    let context: Context?
    /// Number of successfully persisted compaction markers for this session.
    let compactionCount: Int
    /// Cumulative output tokens per second of streaming, or nil when this
    /// session has not streamed anything yet (no duration, or no output).
    /// Deliberately optional: a fabricated "0 tok/s" would look like a stalled
    /// model rather than like "nothing measured yet".
    let outputTokensPerSecond: Double?
    /// [T-ios-composer-telemetry-ttft] Wall-clock seconds this turn waited for
    /// its first real output token, or nil when the latest turn has no honest
    /// measurement (new turn in flight, failure/cancel before any output, session
    /// reload, or never run in this launch). Optional for the same reason as
    /// output speed: a fake "0.0s"/"0ms" would turn "not measured" into a claim.
    let firstTokenLatency: TimeInterval?

    /// Everything this session has moved through the API, cache included.
    /// Matches the sheet's "Input (incl. cache)" + "Output" sections added up.
    var totalTokens: Int { inputTokens + outputTokens + cacheReadTokens + cacheWriteTokens }

    /// Input the provider billed for, cache included — the cache-hit
    /// denominator (identical to the sheet's `totalInput`).
    var billableInputTokens: Int { inputTokens + cacheReadTokens + cacheWriteTokens }

    /// Share of this session's input served from the provider's cache, or nil
    /// when nothing was read from cache yet (showing "0%" would claim a miss
    /// where the provider simply said nothing).
    var cacheHitPercent: Double? {
        guard cacheReadTokens > 0, billableInputTokens > 0 else { return nil }
        return Double(cacheReadTokens) / Double(billableInputTokens) * 100
    }

    /// Nothing worth a strip: no tokens, context, measured speed/latency, or
    /// persisted compaction markers.
    var isEmpty: Bool {
        totalTokens == 0 && context == nil && outputTokensPerSecond == nil
            && firstTokenLatency == nil && compactionCount == 0
    }

    /// Builds a reading for `sessionId`, or nil when there is nothing honest to
    /// show.
    ///
    /// - Returns: nil without a session (a draft chat has no usage of its own,
    ///   and the previous session's figures must not leak into it), and nil for
    ///   an all-zero reading.
    static func make(sessionId: String?,
                     input: Int,
                     output: Int,
                     cacheRead: Int,
                     cacheWrite: Int,
                     usedContext: Int,
                     window: Int,
                     outputTokensPerSecond: Double? = nil,
                     firstTokenLatency: TimeInterval? = nil,
                     compactionCount: Int = 0) -> SessionTelemetry? {
        guard let sessionId, !sessionId.isEmpty else { return nil }
        // Negative counters can only come from a corrupt reload; clamp rather
        // than let them subtract from a total.
        // A speed can arrive as 0 (nothing streamed yet) or garbage (a corrupt
        // or absurd duration); both mean "no honest figure", never a reading.
        let speed = outputTokensPerSecond.flatMap { value in
            value.isFinite && value > 0 ? value : nil
        }
        // [T-ios-composer-telemetry-ttft] Same honesty rule for first-token
        // latency: nil / zero / negative / non-finite all mean "no real
        // measurement for this turn" and drop the segment rather than claiming
        // an instant (or negative) response.
        let firstToken = firstTokenLatency.flatMap { value in
            value.isFinite && value > 0 ? value : nil
        }
        let reading = SessionTelemetry(
            sessionId: sessionId,
            inputTokens: max(0, input),
            outputTokens: max(0, output),
            cacheReadTokens: max(0, cacheRead),
            cacheWriteTokens: max(0, cacheWrite),
            context: (usedContext > 0 && window > 0)
                ? Context(usedTokens: usedContext, windowTokens: window)
                : nil,
            compactionCount: max(0, compactionCount),
            outputTokensPerSecond: speed,
            firstTokenLatency: firstToken
        )
        return reading.isEmpty ? nil : reading
    }

    /// "847", "12.3K", "1.2M" — the same compaction the usage sheet applies, so
    /// the strip and the sheet never disagree about the same number.
    static func compact(_ value: Int) -> String {
        if value >= 1_000_000 { return String(format: "%.1fM", Double(value) / 1_000_000) }
        if value >= 1_000 { return String(format: "%.1fK", Double(value) / 1_000) }
        return "\(value)"
    }

    /// [T-ios-composer-telemetry-ttft] "820ms" under a second, "1.2s" from one
    /// second up — the compact form used by both the strip and the usage
    /// sheet, so the two never disagree about the same figure. Non-positive or
    /// non-finite input renders as an em dash instead of a fake "0ms"/"nans".
    static func latency(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "—" }
        let milliseconds = (seconds * 1000).rounded()
        if milliseconds < 1000 {
            return String(format: "%.0fms", milliseconds)
        }
        return String(format: "%.1fs", seconds)
    }
}
