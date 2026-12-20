//
//  AIChatViewModel+ToolLoading.swift
//  Minis - agent tools: WHEN tools enter the context
//
//  [T-tool-loading-mode] Settings › Agent Tools › Tool Loading offers three
//  modes:
//
//    .alwaysOn — every tool schema and every CLI manual inline, exactly as
//                before this file existed.
//    .onDemand — the four core tools (shell_execute, file_read, file_write,
//                file_edit) keep their full schema. Every other registered
//                tool becomes a one-line stub plus parameter NAMES, and the
//                inline apple-*/minis-* CLI manuals collapse to an index.
//                A new `load_tool_docs` tool returns the full text on request.
//    .auto     — onDemand for sub agents and for models with a ≤64K window,
//                alwaysOn otherwise. The threshold is a product knob
//                (`autoContextWindowThreshold`), not a model capability.
//
//  CACHE CONTRACT (the reason this file is so careful):
//    1. The tools array and the system prompt ARE the cache prefix. The mode
//       is therefore frozen on the session (`SessionInferenceConfig.
//       toolLoadingMode`) the first time it is resolved. Changing the global
//       setting affects only sessions that have not resolved a mode yet —
//       in practice, new conversations.
//    2. We never "load a tool" by appending it to `tools`: that would change
//       the prefix on every load and invalidate the whole conversation.
//       `load_tool_docs` returns text in a tool RESULT, i.e. in history, which
//       is written once and replayed byte-identically afterwards.
//    3. Doc ids in the `load_tool_docs` schema are sorted, so the same
//       session serialises the same schema every turn.
//
//  The CLI manuals themselves stay physically in `rawBaseSystemPrompt`; this
//  file only cuts them out of the outbound copy in onDemand mode. Keeping one
//  copy means `load_tool_docs` returns exactly the text the alwaysOn prompt
//  would have carried, instead of a second, slowly-drifting paraphrase.
//

import Foundation

// MARK: - Mode

/// [T-tool-loading-mode] Persisted as a String (Android writes the same names)
/// but decoded leniently: an integer 0/1/2 from an older build or a backup is
/// accepted too, so a downgrade/upgrade cycle cannot silently reset the mode.
enum ToolLoadingMode: Int, CaseIterable, Identifiable {
    case auto = 0
    case onDemand = 1
    case alwaysOn = 2

    var id: Int { rawValue }

    var storageValue: String {
        switch self {
        case .auto: return "auto"
        case .onDemand: return "onDemand"
        case .alwaysOn: return "alwaysOn"
        }
    }

    init?(storageValue raw: String) {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "auto", "automatic", "0":
            self = .auto
        case "ondemand", "on-demand", "on_demand", "demand", "1":
            self = .onDemand
        case "alwayson", "always-on", "always_on", "always", "2":
            self = .alwaysOn
        default:
            return nil
        }
    }

    /// Localization keys — the enum stays UI-framework-free so the shell and
    /// CLI bridges can read a mode without importing SwiftUI.
    var titleKey: String {
        switch self {
        case .auto: return "Automatic"
        case .onDemand: return "Load on Demand"
        case .alwaysOn: return "Always Available"
        }
    }

    var subtitleKey: String {
        switch self {
        case .auto: return "The app chooses for you"
        case .onDemand: return "More messages, slightly less accurate"
        case .alwaysOn: return "Ready from the start, fewer messages, more accurate"
        }
    }
}

// MARK: - Settings + session freeze

enum ToolLoadingSettings {
    /// The one user-visible switch. Read by ToolsSettingsView and by the
    /// per-request resolution below.
    static let modeKey = "agent.tools.loadingMode"

    /// `.auto` picks `.onDemand` at or below this window. Chosen to match the
    /// document's starting proposal (64K); it is deliberately a named constant
    /// so tuning it does not require touching the resolution logic.
    static let autoContextWindowThreshold = 64_000

    // MARK: Global value

    nonisolated static var globalMode: ToolLoadingMode {
        let d = UserDefaults.standard
        if let raw = d.string(forKey: modeKey), let mode = ToolLoadingMode(storageValue: raw) {
            return mode
        }
        // String is canonical, but accept an Int written by an older build /
        // an Android backup that used raw enum values.
        if let n = d.object(forKey: modeKey) as? Int, let mode = ToolLoadingMode(rawValue: n) {
            return mode
        }
        return .auto
    }

    nonisolated static func setGlobalMode(_ mode: ToolLoadingMode) {
        UserDefaults.standard.set(mode.storageValue, forKey: modeKey)
    }

    // MARK: Pure resolution (also mirrored by the standalone test)

    /// `.auto` → `.onDemand` for a helper or a small window, `.alwaysOn`
    /// otherwise. An explicit mode is never overridden: "always available"
    /// means always, even on a 32K model, and "on demand" means on demand even
    /// on a 1M model.
    nonisolated static func resolve(global: ToolLoadingMode,
                                    contextWindow: Int?,
                                    isHelper: Bool) -> ToolLoadingMode {
        switch global {
        case .auto:
            if isHelper { return .onDemand }
            if let window = contextWindow, window > 0,
               window <= autoContextWindowThreshold {
                return .onDemand
            }
            return .alwaysOn
        case .onDemand, .alwaysOn:
            return global
        }
    }

    // MARK: Session freeze  [T-tool-loading-freeze]

    /// The frozen value, or nil for a session that predates this feature (or
    /// has not resolved a mode yet). Old sessions take the lazy path in
    /// `mode(for:)` and are frozen on their next request.
    @MainActor
    static func frozenMode(for sessionId: String?) -> ToolLoadingMode? {
        guard let sessionId,
              let raw = ProviderConfigStore.shared
                .inferenceConfig(for: sessionId)?.toolLoadingMode,
              let mode = ToolLoadingMode(rawValue: raw)
        else { return nil }
        return mode
    }

    /// The one read the request path uses: frozen value first, otherwise
    /// resolve from the global setting and freeze the answer immediately.
    ///
    /// Freezing here (rather than only at session creation) is deliberate:
    /// every creation tier — new chat, helper, scheduled job, fork, restore —
    /// flows through a first request, while `createInitialBinding` covers only
    /// some of them. This makes the "changing the setting only affects new
    /// conversations" promise true for every tier without nine call sites.
    @MainActor
    static func mode(for sessionId: String?,
                     contextWindow: Int?,
                     isHelper: Bool) -> ToolLoadingMode {
        if let frozen = frozenMode(for: sessionId) { return frozen }
        let resolved = resolve(global: globalMode,
                               contextWindow: contextWindow,
                               isHelper: isHelper)
        if let sessionId, isDefinitive(global: globalMode,
                                       contextWindow: contextWindow, isHelper: isHelper) {
            persist(resolved, for: sessionId)
        }
        return resolved
    }

    /// Idempotent: an already-frozen session is left alone. Called from
    /// `createInitialBinding` so a brand-new conversation is pinned even if the
    /// user opens Settings before sending the first message.
    @MainActor
    static func freeze(for sessionId: String, isHelper: Bool = false) {
        guard frozenMode(for: sessionId) == nil else { return }
        let global = globalMode
        let window = contextWindow(for: sessionId)
        let resolved = resolve(global: global, contextWindow: window, isHelper: isHelper)
        guard isDefinitive(global: global, contextWindow: window, isHelper: isHelper) else {
            // `.auto` + no binding yet: leave the session unfrozen so the
            // first request settles it against the model it actually gets.
            return
        }
        persist(resolved, for: sessionId)
    }

    /// Whether a resolution is final enough to pin. `.auto` needs a real
    /// window (or a helper, where the answer is unconditionally onDemand); an
    /// explicit mode is always final. Without this, a pre-bind probe would
    /// freeze `.alwaysOn` on a small model and keep it for the whole session.
    nonisolated static func isDefinitive(global: ToolLoadingMode,
                                         contextWindow: Int?,
                                         isHelper: Bool) -> Bool {
        if global != .auto { return true }
        return isHelper || contextWindow != nil
    }

    /// Carry a source session's freeze into a freshly created one (fork,
    /// duplicate). No-op when the source never froze.
    @MainActor
    static func copyFreeze(from sourceSessionId: String, to newSessionId: String) {
        guard let frozen = frozenMode(for: sourceSessionId) else { return }
        persist(frozen, for: newSessionId)
    }

    @MainActor
    private static func persist(_ mode: ToolLoadingMode, for sessionId: String) {
        let store = ProviderConfigStore.shared
        var cfg = store.inferenceConfig(for: sessionId) ?? SessionInferenceConfig()
        guard cfg.toolLoadingMode == nil else { return }
        cfg.toolLoadingMode = mode.rawValue
        store.setInferenceConfig(cfg, for: sessionId)
    }

    /// Context window of the model the session actually resolves to. Used only
    /// to settle `.auto`, and only until the mode is frozen.
    @MainActor
    static func contextWindow(for sessionId: String) -> Int? {
        let store = ProviderConfigStore.shared
        guard let binding = store.binding(for: sessionId) else { return nil }
        let entryId: String
        switch binding.primarySource {
        case .directEntry(let id, _):
            entryId = id
        case .group(_, let id):
            entryId = id
        }
        return store.entry(for: entryId)?.model.contextWindowTokens
    }
}

// MARK: - View-model accessors

extension AIChatViewModel {
    /// Resolved, session-frozen mode for this conversation. Nil session ids
    /// (title generation, pre-bind probes) resolve without freezing.
    var resolvedToolLoadingMode: ToolLoadingMode {
        ToolLoadingSettings.mode(for: sessionId,
                                 contextWindow: resolveCurrentEntry()?.model.contextWindowTokens,
                                 isHelper: isHelper)
    }

    /// [T-tool-loading-mode] The inline CLI manuals as a dictionary, keyed by
    /// the same ids `load_tool_docs` accepts. Sliced from the raw prompt so
    /// there is exactly one copy of each manual in the binary.
    var cliManualSections: [String: String] {
        guard let parts = ToolDocCatalog.splitManualBlock(rawBaseSystemPrompt) else { return [:] }
        var sections: [String: String] = [:]
        for entry in ToolDocCatalog.cliEntries {
            if entry.id != "minis-scheduled" || Self.toolEnabled(.scheduled),
               let body = ToolDocCatalog.cliSection(id: entry.id, in: parts.block) {
                sections[entry.id] = body
            }
        }
        return sections
    }

    /// AlwaysOn: the raw prompt with the manual markers removed.
    /// OnDemand: the manual block replaced by the index line.
    func toolLoadingAdjustedPrompt(_ raw: String) -> String {
        guard let parts = ToolDocCatalog.splitManualBlock(raw) else { return raw }
        let body = resolvedToolLoadingMode == .onDemand
            ? ToolDocCatalog.cliIndexSection(browserEnabled: Self.toolEnabled(.browser),
                                              scheduledEnabled: Self.toolEnabled(.scheduled))
            : parts.block
        return parts.prefix + body + parts.suffix
    }
}

// MARK: - Tool schema slimming

extension AgentToolDefinition {
    /// The four tools that stay complete in onDemand mode. Everything else is
    /// discoverable through `load_tool_docs`.
    static let coreToolNames: Set<String> = [
        "shell_execute", "file_read", "file_write", "file_edit",
    ]

    var isCoreTool: Bool { Self.coreToolNames.contains(name) }

    /// One-line description + parameter names/types only.
    ///
    /// The description keeps the FIRST sentence (capped) because it is what
    /// tells the model whether reaching for the tool is worth a docs round
    /// trip; parameter descriptions and enum values are dropped, since those
    /// are exactly what `load_tool_docs` exists to deliver.
    func slimmed() -> AgentToolDefinition {
        let head = Self.oneLineDescription(description)
        let suffix = " Full documentation: load_tool_docs(name: \"\(name)\")."
        return AgentToolDefinition(
            name: name,
            description: head + suffix,
            parameters: parameters.mapValues { $0.slimmed() },
            required: required,
            propertyOrdering: propertyOrdering
        )
    }

    private static func oneLineDescription(_ text: String) -> String {
        let flattened = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // First sentence: a period followed by a space, or the whole string.
        var head = flattened
        if let dot = flattened.range(of: ". ") {
            head = String(flattened[..<dot.lowerBound]) + "."
        }
        if head.count > 180 {
            let cut = String(head.prefix(177))
            if let space = cut.lastIndex(of: " ") {
                head = String(cut[..<space]).trimmingCharacters(in: .whitespaces) + "…"
            } else {
                head = cut + "…"
            }
        }
        return head
    }
}

extension AgentToolParam {
    /// Type + required-ness survive (they are structural); prose does not.
    func slimmed() -> AgentToolParam {
        AgentToolParam(type: type,
                       description: "",
                       enumValues: nil,
                       schema: schema?.slimmed())
    }
}

extension AgentSchemaNode {
    func slimmed() -> AgentSchemaNode {
        switch self {
        case .string(_, _):
            return .string(description: nil)
        case .integer(_):
            return .integer(description: nil)
        case .boolean(_):
            return .boolean(description: nil)
        case .array(_, let items, let minItems, let maxItems):
            return .array(description: nil,
                          items: items.slimmed(),
                          minItems: minItems,
                          maxItems: maxItems)
        case .object(_, let props, let required):
            return .object(description: nil,
                           properties: props.map { (name: $0.name, node: $0.node.slimmed()) },
                           required: required)
        }
    }
}

// MARK: - Documentation catalog

/// [T-tool-loading-mode] The `load_tool_docs` contract.
///
/// Two kinds of document share one id space:
///   • tool ids   — the tool's canonical name (`browser_use`, `read_image`, …),
///                  rendered from the FULL definition, so the text cannot drift
///                  from the schema the alwaysOn path sends;
///   • CLI ids    — one per manual in the system prompt (`apple-cli`,
///                  `minis-open`, …), sliced verbatim out of the raw prompt.
enum ToolDocCatalog {
    static let toolName = "load_tool_docs"

    // Markers around the inline CLI-manual block in rawBaseSystemPrompt.
    // They are stripped from every outbound prompt; they exist only so the
    // block can be located and cut without a fragile 5 KB string compare.
    static let manualBeginMarker = "<<<MINIS-CLI-MANUALS-BEGIN>>>"
    static let manualEndMarker = "<<<MINIS-CLI-MANUALS-END>>>"

    struct Entry {
        let id: String
        let title: String
        let summary: String
        /// First line of the section in the raw prompt.
        let startAnchor: String
        /// Any of these marks the end; the earliest match wins. A manual whose
        /// neighbour is switch-gated lists both possible successors.
        let endAnchors: [String]
    }

    static let cliEntries: [Entry] = [
        Entry(id: "apple-cli",
              title: "Apple framework commands (apple-*)",
              summary: "alarm, bluetooth, calendar, clipboard, device, healthkit, homekit, location, maps, media, nfc, nlp, notification, open, photos, player, reminders, speak, speech, vision, weather",
              startAnchor: "Native Apple framework commands",
              endAnchors: ["minis-open <url-or-path>"]),
        Entry(id: "minis-open",
              title: "minis-open",
              summary: "open a file or URL inside the app's previewer",
              startAnchor: "minis-open <url-or-path>",
              endAnchors: ["minis-sessions-cli:"]),
        Entry(id: "minis-sessions-cli",
              title: "minis-sessions-cli",
              summary: "list, search, read, send, retry and open chat sessions",
              startAnchor: "minis-sessions-cli:",
              endAnchors: ["minis-scheduled:"]),
        Entry(id: "minis-scheduled",
              title: "minis-scheduled",
              summary: "schedule a prompt to run later (once, interval, calendar, chained)",
              startAnchor: "minis-scheduled:",
              endAnchors: ["minis-model-use:"]),
        Entry(id: "minis-model-use",
              title: "minis-model-use",
              summary: "invoke another configured LLM (text, image, audio, video)",
              startAnchor: "minis-model-use:",
              endAnchors: ["minis-browser-use:", "Interactive terminal:"]),
        Entry(id: "minis-browser-use",
              title: "minis-browser-use",
              summary: "the browser_use action set as a shell command",
              startAnchor: "minis-browser-use:",
              endAnchors: ["Interactive terminal:"]),
        Entry(id: "minis-terminal",
              title: "Interactive terminal (minis://open_terminal)",
              summary: "open a terminal for interactive stdin / TUI apps",
              startAnchor: "Interactive terminal:",
              endAnchors: ["minis-config:"]),
        Entry(id: "minis-config",
              title: "minis-config",
              summary: "read or change Minis settings, models, groups and env vars",
              startAnchor: "minis-config:",
              endAnchors: ["Environment variables:"]),
    ]

    /// Ids that actually exist in this build/run. `minis-browser-use` is only
    /// in the prompt when the Browser Use switch is on.
    static func availableCLIIDs(browserEnabled: Bool, scheduledEnabled: Bool = true) -> [String] {
        cliEntries
            .filter { ($0.id != "minis-browser-use" || browserEnabled)
                && ($0.id != "minis-scheduled" || scheduledEnabled) }
            .map(\.id)
    }

    // MARK: Prompt surgery

    static func splitManualBlock(_ raw: String)
        -> (prefix: String, block: String, suffix: String)? {
        guard let begin = raw.range(of: manualBeginMarker),
              let end = raw.range(of: manualEndMarker),
              begin.upperBound <= end.lowerBound
        else { return nil }
        return (String(raw[..<begin.lowerBound]),
                String(raw[begin.upperBound..<end.lowerBound]),
                String(raw[end.upperBound...]))
    }

    /// The replacement for the manual block in onDemand mode.
    static func cliIndexSection(browserEnabled: Bool, scheduledEnabled: Bool = true) -> String {
        var lines: [String] = [
            "Tool and CLI documentation is loaded on demand in this conversation.",
            "The CLI manuals that are normally inline are replaced by this index. Before using one for the first time, call `load_tool_docs` with its id; the returned text is written to history once and stays valid for the rest of the session.",
            "",
            "CLI ids:",
        ]
        for entry in cliEntries
            where (entry.id != "minis-browser-use" || browserEnabled)
                && (entry.id != "minis-scheduled" || scheduledEnabled) {
            lines.append("- `\(entry.id)` — \(entry.title): \(entry.summary).")
        }
        lines.append("")
        lines.append("Tools whose schema is abbreviated in this mode (browser_use, read_image, memory_get/memory_write, subagent_task, user_ask, …) use the same mechanism: pass the tool's own name (e.g. `browser_use`). `list` prints every available id.")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    // MARK: Lookup

    /// `name == "list"` or empty → the index of ids. Unknown → an error plus
    /// the index, so one bad call self-corrects instead of dead-ending.
    static func document(named rawName: String,
                         tools: [AgentToolDefinition],
                         manualSections: [String: String]) -> String {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name.lowercased() == "list" {
            return availableList(tools: tools, manualSections: manualSections)
        }
        if let tool = tools.first(where: { $0.name == name }) {
            return render(tool: tool)
        }
        if cliEntries.contains(where: { $0.id == name }) {
            guard let body = manualSections[name], !body.isEmpty else {
                return "Error: `\(name)` is not available in this conversation (its switch is off).\n\n"
                    + availableList(tools: tools, manualSections: manualSections)
            }
            return body.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return "Error: Unknown document id '\(name)'.\n\n"
            + availableList(tools: tools, manualSections: manualSections)
    }

    static func cliSection(id: String, in block: String) -> String? {
        guard let entry = cliEntries.first(where: { $0.id == id }),
              let start = block.range(of: entry.startAnchor)
        else { return nil }
        var end = block.endIndex
        for anchor in entry.endAnchors {
            if let r = block.range(of: anchor, range: start.upperBound..<block.endIndex),
               r.lowerBound < end {
                end = r.lowerBound
            }
        }
        let body = String(block[start.lowerBound..<end])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? nil : body
    }

    static func availableList(tools: [AgentToolDefinition],
                              manualSections: [String: String]? = nil) -> String {
        var lines = ["Available document ids:", "", "Tools:"]
        for tool in tools {
            lines.append("- `\(tool.name)` — \(AgentToolDefinition.coreToolNames.contains(tool.name) ? "core (full schema already)" : "abbreviated in this mode")")
        }
        lines.append("")
        lines.append("CLI manuals:")
        for entry in cliEntries
            where manualSections == nil || manualSections?[entry.id] != nil {
            lines.append("- `\(entry.id)` — \(entry.title)")
        }
        lines.append("")
        lines.append("Call `load_tool_docs` with one of these ids and a `tool_title`.")
        return lines.joined(separator: "\n")
    }

    static func render(tool: AgentToolDefinition) -> String {
        var lines: [String] = [
            "# \(tool.name) — full documentation",
            "",
            tool.description,
            "",
            "## Parameters",
        ]
        let names = orderedParameterNames(tool)
        if names.isEmpty {
            lines.append("(none)")
        }
        for key in names {
            guard let p = tool.parameters[key] else { continue }
            var meta: [String] = [p.type.rawValue]
            if tool.required.contains(key) { meta.append("required") }
            if let values = p.enumValues, !values.isEmpty {
                meta.append("one of: " + values.joined(separator: ", "))
            } else if p.type == .array, let schema = p.schema {
                meta.append("items: " + schema.estimationText)
            }
            var line = "- `\(key)` (\(meta.joined(separator: ", ")))"
            let desc = p.description.trimmingCharacters(in: .whitespacesAndNewlines)
            if !desc.isEmpty { line += ": " + desc }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    /// propertyOrdering first (it is what the provider tells the model to
    /// emit), then any remaining keys alphabetically — deterministic output so
    /// the same tool renders byte-identically every time.
    static func orderedParameterNames(_ tool: AgentToolDefinition) -> [String] {
        var ordered: [String] = []
        for name in tool.propertyOrdering ?? [] where tool.parameters[name] != nil {
            if !ordered.contains(name) { ordered.append(name) }
        }
        let rest = tool.parameters.keys.filter { !ordered.contains($0) }.sorted()
        return ordered + rest
    }

    /// The tool definition injected in onDemand mode. `available` is sorted by
    /// the caller, which keeps the serialized schema byte-stable per session.
    static func definition(available: [String]) -> AgentToolDefinition {
        AgentToolDefinition(
            name: toolName,
            description: "Return the full documentation for a tool or CLI whose schema/manual is abbreviated in this conversation. The result is written to the conversation once, so call this before using an abbreviated tool for the first time — do not guess its parameters. Use name=\"list\" to see every id.",
            parameters: [
                "tool_title": AgentToolParam(
                    type: .string,
                    description: "A concise 5-10 word summary of what this tool call does, shown to the user (e.g. 'Load browser_use documentation'). Use the same language as the user."
                ),
                "name": AgentToolParam(
                    type: .string,
                    description: "Document id: a tool name (e.g. browser_use, read_image) or a CLI id (e.g. apple-cli, minis-scheduled). \"list\" prints every id.",
                    enumValues: available.isEmpty ? nil : available
                ),
            ],
            required: ["tool_title", "name"],
            propertyOrdering: ["tool_title", "name"]
        )
    }
}
