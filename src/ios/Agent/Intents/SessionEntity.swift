import AppIntents
import Foundation

// [ios14] App Intents is iOS 16: the whole file is compiled only when the
// SDK ships it, and every AppIntents-conforming type below is annotated
// `@available(iOS 16.0, *)` so a 14.0 deployment target stays valid.
#if canImport(AppIntents)

/// Wraps a ChatSession as an AppEntity so Shortcuts can reference sessions by name.
@available(iOS 16.0, *)
struct SessionEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "New Session")
    static var defaultQuery = SessionEntityQuery()

    var id: String
    var displayName: String
    var modelId: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(displayName)")
    }

    init(id: String, displayName: String, modelId: String) {
        self.id = id
        self.displayName = displayName
        self.modelId = modelId
    }

    init(from session: ChatSession) {
        self.id = session.id
        self.displayName = session.title ?? "Untitled"
        self.modelId = session.modelId
    }
}

@available(iOS 16.0, *)
struct SessionEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [SessionEntity] {
        var results: [SessionEntity] = []
        for id in identifiers {
            if let session = await ChatStore.shared.getSession(id) {
                results.append(SessionEntity(from: session))
            }
        }
        return results
    }

    func suggestedEntities() async throws -> [SessionEntity] {
        let sessions = await ChatStore.shared.listSessions().filter { !$0.isChild }
        return sessions.prefix(100).map { SessionEntity(from: $0) }
    }
}
#endif
