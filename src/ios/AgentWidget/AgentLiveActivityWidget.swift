import ActivityKit
import SwiftUI
import WidgetKit

/// The widget target does not compile SoulStore, so it keeps the same
/// display rule locally: empty or the legacy default name shows "Minis Pro".
private func activityDisplayName(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty || trimmed == "Minis" { return "Minis Pro" }
    return trimmed
}


@available(iOSApplicationExtension 16.2, *)
struct AgentLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AgentActivityAttributes.self) { context in
            AgentLockScreenView(
                attributes: context.attributes,
                state: context.state
            )
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    // [T-island-polish] Gradient avatar + name, with the
                    // running / done count under it.
                    HStack(spacing: 7) {
                        IslandBadge(done: context.state.allCompleted, size: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(activityDisplayName(context.state.soulName))
                                .font(.caption.bold())
                                .lineLimit(1)
                            Text(context.state.allCompleted
                                 ? doneSummary(context.state.sessions.count)
                                 : doingSummary(context.state.activeSessionCount))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .contentTransition(.numericText())
                        }
                    }
                    .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    // [T-island-polish] What is running now, in a ring that
                    // turns green when everything is done.
                    ZStack {
                        Circle()
                            .strokeBorder(context.state.allCompleted ? IslandStyle.done : IslandStyle.brand, lineWidth: 2)
                        IslandSymbol(name: context.state.allCompleted
                                     ? "checkmark"
                                     : (context.state.currentSession?.toolIcon ?? "sparkles"))
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(context.state.allCompleted ? IslandStyle.done : IslandStyle.brand)
                    }
                    .frame(width: 30, height: 30)
                    .padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let session = context.state.currentSession {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 0) {
                                Image(systemName: "bubble.left.fill")
                                    .font(.caption)
                                    .foregroundColor(.blue)
                                    .padding(.trailing, 5)
                                Text(session.title)
                                    .font(.callout.bold())
                                    .lineLimit(1)
                                    .id(session.title)
                                    .transition(.push(from: .bottom).combined(with: .opacity))
                                if context.state.activeSessionCount > 1 {
                                    Text("\(context.state.carouselIndex + 1)/\(context.state.activeSessionCount)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundColor(Color(UIColor.tertiaryLabel))
                                        .padding(.leading, 4)
                                }
                                Spacer(minLength: 6)
                                // [T-ios-live-activity-soft-finish] Hide the
                                // running timer once the task is completed — the
                                // soft-finished state is a resting view, so the
                                // .timer must stop ticking (it kept counting up
                                // even after "Completed" showed). Matches the Lock
                                // Screen view's guard.
                                if !session.isCompleted, session.showsRunClock {
                                    Text("00:00")
                                        .font(.caption2.monospacedDigit())
                                        .hidden()
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .overlay {
                                            RunClock(session: session, startDate: context.attributes.startDate)
                                        }
                                        .background(.white.opacity(0.12), in: Capsule())
                                } else if let finishedAt = context.state.finishedAt {
                                    // [T-ios-live-activity-privacy-duration]
                                    // Resting state: static total run time in
                                    // the slot the live timer occupied.
                                    Text(totalRunTime(from: context.attributes.startDate, to: finishedAt))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundColor(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(.white.opacity(0.12), in: Capsule())
                                }
                            }
                            if session.isCompleted {
                                HStack(alignment: .top, spacing: 5) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.caption)
                                        .foregroundColor(.green)
                                    if !session.lastMessage.isEmpty {
                                        Text(session.lastMessage)
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    // [T-ios-live-activity-privacy-mode] Loop count is
                                    // agent activity metadata — hidden in Privacy Mode.
                                    if !context.state.privacyMode {
                                        Text("Loop \(session.loopIteration)")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundColor(Color(UIColor.tertiaryLabel))
                                    }
                                }
                            } else {
                                HStack(spacing: 5) {
                                    IslandSymbol(name: session.toolIcon)
                                        .font(.caption)
                                        .foregroundStyle(session.isScheduledWait
                                                         ? AnyShapeStyle(Color.orange) : AnyShapeStyle(IslandStyle.brand))
                                    // Each new step slides up into place.
                                    Text(session.toolStatus)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                        .id(session.toolStatus)
                                        .transition(.push(from: .bottom).combined(with: .opacity))
                                    Spacer()
                                    if !context.state.privacyMode, !session.isScheduledWait {
                                        Text("Loop \(session.loopIteration)")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundColor(Color(UIColor.tertiaryLabel))
                                    }
                                }
                            }
                        }
                        .padding(.leading, 8)
                        .padding(.trailing, 8)
                        .padding(.top, 4)
                    }
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    IslandBadge(done: context.state.allCompleted, size: 20)
                    Text("\(context.state.allCompleted ? context.state.sessions.count : context.state.activeSessionCount)")
                        .font(.callout.bold())
                        .contentTransition(.numericText())
                }
            } compactTrailing: {
                CompactTrailingView(state: context.state)
            } minimal: {
                MinimalIconView(state: context.state)
            }
            // [T-island-polish] A thin tint around the island: brand blue
            // while working, green when done.
            .keylineTint(context.state.allCompleted ? Color.green : IslandStyle.brandColor)
        }
    }
}

// MARK: - Island styling [T-island-polish]

/// Live Activities cannot loop animations; what they CAN animate is each
/// content update (numbers counting, symbols swapping, text sliding in), so
/// that is where the motion goes, on top of a gradient look.
@available(iOSApplicationExtension 16.2, *)
enum IslandStyle {
    static let brandColor = Color(red: 0.36, green: 0.47, blue: 1.0)
    static let brand = LinearGradient(
        colors: [Color(red: 0.35, green: 0.8, blue: 1.0), IslandStyle.brandColor, Color(red: 0.66, green: 0.42, blue: 1.0)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    static let done = LinearGradient(
        colors: [Color(red: 0.4, green: 0.9, blue: 0.75), .green],
        startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// Gradient disc with sparkles while working, a check once everything is done;
/// the glyph swaps with a pop.
@available(iOSApplicationExtension 16.2, *)
struct IslandBadge: View {
    let done: Bool
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(done ? IslandStyle.done : IslandStyle.brand)
            IslandSymbol(name: done ? "checkmark" : "sparkles")
                .font(.system(size: size * 0.48, weight: .heavy))
                .foregroundColor(.white)
        }
        .frame(width: size, height: size)
    }
}

/// An SF Symbol that animates when it changes: the system replace effect on
/// iOS 17+, a push-up swap on 16.
@available(iOSApplicationExtension 16.2, *)
struct IslandSymbol: View {
    let name: String

    var body: some View {
        if #available(iOSApplicationExtension 17.0, *) {
            Image(systemName: name)
                .contentTransition(.symbolEffect(.replace))
        } else {
            Image(systemName: name)
                .id(name)
                .transition(.push(from: .bottom).combined(with: .opacity))
        }
    }
}

// MARK: - Audio Toggle Pill (T-ios-live-activity-audio-toggle)

/// Small capsule matching the Agent-identity pill's styling, showing the current
/// play/pause state of the app's audio narration. On iOS 17+ it's an interactive
/// `Button(intent:)` that toggles playback without opening the app; on iOS 16.x
/// (no `Button(intent:)` in Live Activities) it degrades to a status-only glyph.
@available(iOSApplicationExtension 16.2, *)
struct AudioTogglePill: View {
    let isPlaying: Bool

    private var glyph: some View {
        // Speaker glyphs, not the generic transport play/pause pair: this control
        // governs SPEECH (read-aloud), and a speaker reads as "voice" where
        // play/pause reads as "media player". State-indicating (what IS happening),
        // matching how Apple's own audio controls behave — wave = currently
        // speaking, slash = muted/paused.
        Image(systemName: isPlaying ? "speaker.wave.2.fill" : "speaker.slash.fill")
            .font(.caption2.bold())
            .foregroundColor(.white)
            // The two speaker glyphs have different intrinsic widths (the wave
            // variant is wider), so a fixed 16pt box would clip one of them and
            // make the capsule jump on toggle. Give it room and center.
            .frame(width: 20, height: 16)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(.white.opacity(0.15), in: Capsule())
            // Swap the glyph with a fade so the icon flips smoothly when the
            // toggle intent lands. `.id` forces the transition per state.
            .id(isPlaying)
            .transition(.opacity.animation(.easeInOut(duration: 0.2)))
    }

    var body: some View {
        if #available(iOSApplicationExtension 17.0, *) {
            Button(intent: AudioTogglePlaybackIntent()) {
                glyph
            }
            .buttonStyle(.plain)
        } else {
            glyph
        }
    }
}

// MARK: - Lock Screen View

@available(iOSApplicationExtension 16.2, *)
struct AgentLockScreenView: View {
    let attributes: AgentActivityAttributes
    let state: AgentActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 3) {
                    Image(systemName: "sparkles")
                        .font(.caption2)
                    Text(activityDisplayName(state.soulName))
                        .font(.caption.bold())
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.white.opacity(0.15), in: Capsule())
                // [T-ios-live-activity-audio-toggle] Audio play/pause control on
                // the Lock Screen too, beside the identity capsule.
                if state.isAudioLoaded {
                    AudioTogglePill(isPlaying: state.isAudioPlaying)
                }
                Spacer()
                // [T-ios-live-activity-status-summary] Text-only progress.
                //
                // The green checkmark that used to sit here duplicated the one
                // already drawn on each completed task row below (see
                // `session.isCompleted` further down) — same glyph, same
                // colour, ~40pt apart. The row icon is the one that carries
                // per-task meaning, so this badge drops the icon and keeps only
                // the count, which is the thing the row cannot show.
                //
                // The capsule tint still distinguishes the two states, so
                // removing the glyph costs no information.
                if state.allCompleted {
                    Text(doneSummary(state.sessions.count))
                        .font(.caption.bold())
                        .contentTransition(.numericText())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.green.opacity(0.18), in: Capsule())
                } else {
                    Text(doingSummary(state.activeSessionCount))
                        .font(.caption.bold())
                        .contentTransition(.numericText())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.white.opacity(0.15), in: Capsule())
                }
            }

            if let session = state.currentSession {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: "bubble.left.fill")
                            .font(.caption)
                            .foregroundColor(.blue)
                        Text(session.title)
                            .font(.subheadline.bold())
                            .lineLimit(1)
                        if state.activeSessionCount > 1 {
                            Text("\(state.carouselIndex + 1)/\(state.activeSessionCount)")
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(Color(UIColor.tertiaryLabel))
                        }
                        Spacer(minLength: 6)
                        if !session.isCompleted, session.showsRunClock {
                            Text("00:00")
                                .font(.caption2.monospacedDigit())
                                .hidden()
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .overlay {
                                    RunClock(session: session, startDate: attributes.startDate)
                                }
                                .background(.white.opacity(0.12), in: Capsule())
                        } else if let finishedAt = state.finishedAt {
                            // [T-ios-live-activity-privacy-duration] Static
                            // total run time in the resting state.
                            Text(totalRunTime(from: attributes.startDate, to: finishedAt))
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.white.opacity(0.12), in: Capsule())
                        }
                    }
                    if session.isCompleted {
                        HStack(alignment: .top, spacing: 5) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundColor(.green)
                            if !session.lastMessage.isEmpty {
                                Text(session.lastMessage)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    } else {
                        HStack(spacing: 5) {
                            Image(systemName: session.toolIcon)
                                .font(.caption)
                                .foregroundColor(session.isScheduledWait ? .orange : .blue)
                                .id(session.toolIcon)
                                .transition(.opacity.animation(.easeInOut(duration: 0.35)))
                            Text(session.toolStatus)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .contentTransition(.interpolate)
                            Spacer()
                            // [T-ios-live-activity-privacy-mode] Hide loop count.
                            // [T-live-activity-scheduled] A waiting card has no loop.
                            if !state.privacyMode, !session.isScheduledWait {
                                Text("Loop \(session.loopIteration)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundColor(Color(UIColor.tertiaryLabel))
                            }
                        }
                    }
                }
            }
        }
        .padding()
    }
}

// MARK: - Minimal Icon (multi-Activity collapsed state)

/// When several Live Activities collapse into per-app minimal dots, this is the
/// single icon iOS shows for ours. It alternates each refresh between the
/// most-recently-invoked tool's icon and the session-count badge, so the user
/// gets both "what's running right now" and "how many tasks" over time.
@available(iOSApplicationExtension 16.2, *)
struct MinimalIconView: View {
    let state: AgentActivityAttributes.ContentState

    var body: some View {
        if state.allCompleted {
            IslandBadge(done: true, size: 18)
        } else if state.minimalShowsTool && !state.latestToolIcon.isEmpty {
            IslandSymbol(name: state.latestToolIcon)
                .font(.caption)
                .foregroundStyle(IslandStyle.brand)
        } else {
            ZStack {
                Image(systemName: "list.bullet.circle")
                    .font(.caption)
                Text("\(state.activeSessionCount)")
                    .font(.system(size: 7, weight: .bold).monospacedDigit())
                    .offset(x: 6, y: -6)
            }
        }
    }
}

// MARK: - Compact Trailing

@available(iOSApplicationExtension 16.2, *)
struct CompactTrailingView: View {
    let state: AgentActivityAttributes.ContentState

    var body: some View {
        // [T-island-polish] Gradient tool glyph that swaps with an animation;
        // a green check once everything is done.
        if state.allCompleted {
            IslandSymbol(name: "checkmark.circle.fill")
                .font(.body)
                .foregroundStyle(IslandStyle.done)
        } else {
            IslandSymbol(name: state.currentSession?.toolIcon ?? "ellipsis.circle")
                .font(.body)
                .foregroundStyle(IslandStyle.brand)
        }
    }
}

// MARK: - Duration formatting

/// [T-ios-live-activity-privacy-duration] Static "total run time" string for
/// the completed resting state (e.g. "3m 12s", "1h 5m"). System formatter →
/// localized unit abbreviations without any catalog dependency.
/// [T-live-activity-scheduled] The time capsule on a card: how long the task
/// has run, or, on a card waiting for its next scheduled run, the countdown to
/// it. Both are system-rendered timers, so the activity needs no per-second
/// update.
@available(iOSApplicationExtension 16.2, *)
struct RunClock: View {
    let session: LiveSessionSnapshot
    let startDate: Date

    var body: some View {
        if session.isScheduledWait, let next = session.nextRunAt {
            Text(timerInterval: Date()...max(next, Date()), countsDown: true)
                .font(.caption2.monospacedDigit())
                .multilineTextAlignment(.center)
                .foregroundColor(.orange)
        } else {
            Text(startDate, style: .timer)
                .font(.caption2.monospacedDigit())
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
        }
    }
}

extension LiveSessionSnapshot {
    /// A card waiting on another task's completion has no time to show.
    var showsRunClock: Bool { !(isScheduledWait && nextRunAt == nil) }
}

@available(iOSApplicationExtension 16.2, *)
func totalRunTime(from start: Date, to end: Date) -> String {
    let formatter = DateComponentsFormatter()
    let interval = end.timeIntervalSince(start)
    formatter.allowedUnits = interval >= 3600 ? [.hour, .minute] : [.minute, .second]
    formatter.unitsStyle = .abbreviated
    return formatter.string(from: max(0, interval)) ?? ""
}

// MARK: - ContentState helpers

@available(iOS 16.2, *)
extension AgentActivityAttributes.ContentState {
    var currentSession: LiveSessionSnapshot? {
        guard !sessions.isEmpty else { return nil }
        let idx = carouselIndex % sessions.count
        return sessions[idx]
    }

    var distinctToolIcons: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for s in sessions {
            if seen.insert(s.toolIcon).inserted {
                result.append(s.toolIcon)
            }
        }
        return result
    }
}

// MARK: - Status summary text

// [T-ios-live-activity-status-summary] The Lock Screen badge's progress text.
//
// Whole-phrase keys, not "\(n) " + a separate word. English puts the count
// first ("2 doing") and Chinese puts it last ("进行中 2"), so a
// number-plus-noun concatenation cannot express both — the count has to be an
// argument inside the localized string, letting each locale place it.
//
// `String.LocalizedStringResource` (not `String(localized:)`) because this runs
// in the widget extension: it resolves against the extension's own bundle at
// render time, which is what lets a Live Activity follow the device language.
//
// Plurals are handled by the catalog's plural rules rather than a Swift
// ternary, so a locale with more than two forms (ru has three) is expressible
// without touching this code.

/// "1 done" / "3 done" — English; "已完成 1" — Chinese.
@available(iOS 16.2, *)
private func doneSummary(_ count: Int) -> String {
    // Lock Screen Live Activity badge: how many agent tasks finished.
    // Kept as a plain string because this extension target does not compile
    // AppLocalization.swift; the widget's own bundle carries the translation.
    String.localizedStringWithFormat(AppLocalizedFallback.done, count)
}

/// "1 doing" / "2 doing" — English; "进行中 2" — Chinese.
@available(iOS 16.2, *)
private func doingSummary(_ count: Int) -> String {
    // Lock Screen Live Activity badge: how many agent tasks are still running.
    String.localizedStringWithFormat(AppLocalizedFallback.doing, count)
}


// MARK: - Widget-local strings

/// `AppLocalized` lives in `Shared/AppLocalization.swift`, which is not a member
/// of the `AgentWidgetExtension` target. These two strings are the extension's
/// only user-visible copy, so they are declared locally and looked up in the
/// widget bundle (falling back to the English source string).
private enum AppLocalizedFallback {
    static var done: String {
        NSLocalizedString("%lld done", tableName: nil, bundle: .main,
                          value: "%lld done", comment: "Live Activity badge: tasks finished")
    }
    static var doing: String {
        NSLocalizedString("%lld doing", tableName: nil, bundle: .main,
                          value: "%lld doing", comment: "Live Activity badge: tasks running")
    }
}
