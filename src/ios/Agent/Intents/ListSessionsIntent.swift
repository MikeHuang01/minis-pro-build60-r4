import AppIntents
import Foundation

// [ios14] App Intents is iOS 16: the whole file is compiled only when the
// SDK ships it, and every AppIntents-conforming type below is annotated
// `@available(iOS 16.0, *)` so a 14.0 deployment target stays valid.
#if canImport(AppIntents)

/// Lists all chat sessions — useful for automation scripts that need a session ID.
@available(iOS 16.0, *)
struct ListSessionsIntent: AppIntent {
    static var title: LocalizedStringResource = "List Sessions"
    static var description = IntentDescription("Lists all Minis Pro chat sessions with their titles and IDs.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let sessions = await ChatStore.shared.listSessions().filter { !$0.isChild }

        if sessions.isEmpty {
            return .result(value: "No sessions found.")
        }

        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated

        let lines = sessions.map { session -> String in
            let title = session.title ?? "Untitled"
            let age = formatter.localizedString(for: session.updatedAt, relativeTo: Date())
            return "\(title) (\(age)) — \(session.id)"
        }

        return .result(value: lines.joined(separator: "\n"))
    }
}
#endif
