import AppIntents
import Foundation

// [ios14] App Intents is iOS 16: the whole file is compiled only when the
// SDK ships it, and every AppIntents-conforming type below is annotated
// `@available(iOS 16.0, *)` so a 14.0 deployment target stays valid.
#if canImport(AppIntents)

/// Structured result returned by SendPromptIntent, usable in Shortcuts automation chains.
@available(iOS 16.0, *)
struct SendPromptResult: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Prompt Result")
    static var defaultQuery = SendPromptResultQuery()

    var id: String  // session ID

    @Property(title: "Session ID")
    var sessionId: String

    @Property(title: "Model")
    var modelName: String

    @Property(title: "Status")
    var status: String

    @Property(title: "Is New Session")
    var isNewSession: Bool

    @Property(title: "Prompt")
    var prompt: String

    @Property(title: "Response")
    var responseText: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(sessionId)",
            subtitle: "\(modelName) · \(status)"
        )
    }

    init(sessionId: String, modelName: String, status: String, isNewSession: Bool, prompt: String = "", responseText: String = "") {
        self.id = sessionId
        self.sessionId = sessionId
        self.modelName = modelName
        self.status = status
        self.isNewSession = isNewSession
        self.prompt = prompt
        self.responseText = responseText
    }
}

/// Minimal query — result entities are ephemeral, not persisted.
@available(iOS 16.0, *)
struct SendPromptResultQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [SendPromptResult] {
        []
    }
}
#endif
