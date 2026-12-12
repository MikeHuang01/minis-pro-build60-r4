import AppIntents
import Foundation

// [ios14] App Intents is iOS 16: the whole file is compiled only when the
// SDK ships it, and every AppIntents-conforming type below is annotated
// `@available(iOS 16.0, *)` so a 14.0 deployment target stays valid.
#if canImport(AppIntents)

/// Opens a specific chat session in the Minis app.
@available(iOS 16.0, *)
struct OpenSessionIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Session"
    static var description = IntentDescription("Opens a Minis Pro chat session in the app.")
    static var openAppWhenRun = true

    @Parameter(title: "Session")
    var session: SessionEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(
            name: .openSessionFromIntent,
            object: nil,
            userInfo: ["sessionId": session.id]
        )
        return .result()
    }
}

extension Notification.Name {
    static let openSessionFromIntent = Notification.Name("openSessionFromIntent")
}
#endif
