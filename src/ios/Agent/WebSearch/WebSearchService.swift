import Foundation

/// Local web-search settings and HTTP adapters. API keys are stored in Keychain
/// and never placed in prompts, request logs, or tool results.
enum WebSearchSettings {
    static let providerKey = "webSearch.api.provider"
    static let sourceKey = "chat.tools.webSearchSource"
    static let overridePrefix = "webSearch.adapterOverride."
    private static let keychainInstance = "web-search-global"
    private static let keychainAccount = "web-search-api-key"
    static var isConfigured: Bool {
        provider != .none && !(apiKey).isEmpty
    }
    static var provider: Provider {
        Provider(rawValue: UserDefaults.standard.string(forKey: providerKey) ?? "tavily") ?? .tavily
    }
    static var apiKey: String { ProviderKeychainHelper.loadOAuthString(instanceId: keychainInstance, account: keychainAccount) ?? "" }
    static func saveAPIKey(_ value: String) {
        if value.isEmpty { ProviderKeychainHelper.deleteOAuthString(instanceId: keychainInstance, account: keychainAccount) }
        else { ProviderKeychainHelper.saveOAuthString(value, instanceId: keychainInstance, account: keychainAccount) }
    }
    static var source: String { UserDefaults.standard.string(forKey: sourceKey) ?? "follow" }
    static func adapterOverride(providerId: String) -> String {
        UserDefaults.standard.string(forKey: overridePrefix + providerId) ?? "automatic"
    }
    @MainActor static var currentModelHasAdapter: Bool {
        ProviderConfigStore.shared.config.instances.contains { instance in
            instance.isEnabled && WebSearchService.automaticAdapter(instance.providerType) != "off"
        } || isConfigured
    }
    @MainActor static func isAvailable(currentEntryId: String?) -> Bool {
        if source != "follow" {
            guard let group = ProviderConfigStore.shared.config.modelGroups.first(where: { $0.id == source }) else { return false }
            return group.memberEntryIds.contains { id in
                guard let entry = ProviderConfigStore.shared.entry(for: id),
                      let instance = ProviderConfigStore.shared.instance(for: entry.providerInstanceId) else { return false }
                return adapterAvailable(adapterOverride(providerId: instance.id), providerType: instance.providerType)
            }
        }
        guard let entry = currentEntryId.flatMap({ ProviderConfigStore.shared.entry(for: $0) }),
              let instance = ProviderConfigStore.shared.instance(for: entry.providerInstanceId) else { return false }
        return adapterAvailable(adapterOverride(providerId: instance.id), providerType: instance.providerType)
    }
    static func adapterAvailable(_ override: String, providerType: ProviderType) -> Bool {
        if override == "off" { return false }
        let adapter = override == "automatic" ? WebSearchService.automaticAdapter(providerType) : override
        if ["tavily", "brave", "exa"].contains(adapter) { return isConfigured }
        return ["anthropic", "openaiResponses", "openaiChat", "gemini"].contains(adapter)
    }

    enum Provider: String, CaseIterable, Identifiable {
        case tavily, brave, exa, none
        var id: String { rawValue }
        var title: String {
            switch self {
            case .tavily: return "Tavily"
            case .brave: return "Brave Search"
            case .exa: return "Exa"
            case .none: return "Not configured"
            }
        }
        var keyPlaceholder: String { self == .brave ? "Brave Search API key" : "API key" }
    }
}

enum WebSearchService {
    struct Result { let output: String; let success: Bool }
    private struct SearchItem: Decodable { let title: String?; let url: String?; let content: String?; let description: String? }

    @MainActor static func search(argsJson: String, currentEntryId: String? = nil) async -> Result {
        guard let data = argsJson.data(using: .utf8),
              let args = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let query = (args["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty else {
            return Result(output: "Error: web_search needs a non-empty query.", success: false)
        }
        let count = min(10, max(1, args["max_results"] as? Int ?? 5))
        let store = ProviderConfigStore.shared
        let candidates: [ModelEntry]
        if WebSearchSettings.source == "follow" {
            candidates = currentEntryId.flatMap { store.entry(for: $0) }.map { [$0] } ?? []
        } else if let group = store.config.modelGroups.first(where: { $0.id == WebSearchSettings.source }) {
            candidates = group.memberEntryIds.compactMap { store.entry(for: $0) }
        } else {
            candidates = []
        }
        if candidates.isEmpty {
            return Result(output: "Error: web search is not available - no Web Search group is set and this model's provider has no search adapter.", success: false)
        }
        var errors: [String] = []
        for entry in candidates {
            guard let instance = store.instance(for: entry.providerInstanceId) else { continue }
            let override = WebSearchSettings.adapterOverride(providerId: instance.id)
            if override == "off" { errors.append("\(instance.label): adapter off"); continue }
            let adapter = override == "automatic" ? automaticAdapter(instance.providerType) : override
            if ["tavily", "brave", "exa"].contains(adapter) {
                guard WebSearchSettings.isConfigured else { errors.append("\(instance.label): Search API not configured"); continue }
                let result = await searchIndependent(query: query, count: count, provider: WebSearchSettings.Provider(rawValue: adapter) ?? .none)
                if result.success { return result }
                errors.append(result.output)
            } else if let result = await searchNative(query: query, count: count, entry: entry, instance: instance, adapter: adapter) {
                if result.success { return result }
                errors.append(result.output)
            } else {
                errors.append("\(instance.label): no compatible Web Search adapter")
            }
        }
        return Result(output: errors.isEmpty ? "Error: web search is not available - no Web Search group is set and this model's provider has no search adapter." : "Error: all Web Search sources failed. " + errors.joined(separator: " | "), success: false)
    }

    fileprivate static func automaticAdapter(_ type: ProviderType) -> String {
        switch type {
        case .anthropic: return "anthropic"
        case .openAIResponses: return "openaiResponses"
        case .openAI, .openRouter, .xAI, .kimiCode, .githubCopilot: return "openaiChat"
        case .gemini: return "gemini"
        default: return "off"
        }
    }

    private static func searchNative(query: String, count: Int, entry: ModelEntry, instance: ProviderInstance, adapter: String) async -> Result? {
        guard let key = ProviderKeychainHelper.loadAPIKey(instanceId: instance.id), !key.isEmpty else { return Result(output: "Error: provider API key is unavailable.", success: false) }
        do {
            let configuredBase = instance.effectiveCustomBaseURL ?? defaultBase(instance.providerType)
            let base: String
            if instance.appendV1Suffix && configuredBase.hasSuffix("/v1") {
                base = String(configuredBase.dropLast(3))
            } else {
                base = configuredBase
            }
            let body: [String: Any]
            let path = endpointPath(adapter: adapter, appendV1: instance.appendV1Suffix)
            var request = URLRequest(url: URL(string: base.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path)!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            switch adapter {
            case "anthropic":
                request.setValue(key, forHTTPHeaderField: "x-api-key")
                request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                request.setValue("web_search_20250305", forHTTPHeaderField: "anthropic-beta")
                body = ["model": entry.model.id, "max_tokens": 1800, "messages": [["role": "user", "content": query]], "tools": [["type": "web_search_20250305", "name": "web_search", "max_uses": 3]]]
            case "openaiResponses":
                request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
                body = ["model": entry.model.id, "input": query, "tools": [["type": "web_search"]], "max_output_tokens": 1800]
            case "openaiChat":
                request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
                body = ["model": entry.model.id, "messages": [["role": "user", "content": query]], "web_search_options": ["search_context_size": "medium"], "max_tokens": 1800]
            case "gemini":
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                body = ["contents": [["role": "user", "parts": [["text": query]]]], "tools": [["googleSearch": [:]]], "generationConfig": ["maxOutputTokens": 1800]]
            default: return nil
            }
            if adapter == "gemini" {
                let geminiPath = (instance.appendV1Suffix ? "/v1beta/models/" : "/models/") + "\(entry.model.id):generateContent?key=\(key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key)"
                request.url = URL(string: base.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + geminiPath)
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, response) = try await perform(request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return Result(output: "Error: \(adapter) Web Search returned HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1).", success: false)
            }
            let text = parseNative(data, adapter: adapter)
            return Result(output: text.isEmpty ? "Error: \(adapter) search response contained no result text." : text, success: !text.isEmpty)
        } catch { return Result(output: "Error: \(adapter) Web Search failed (\(error.localizedDescription)).", success: false) }
    }

    private static func defaultBase(_ type: ProviderType) -> String {
        switch type {
        case .anthropic: return "https://api.anthropic.com"
        case .gemini: return "https://generativelanguage.googleapis.com"
        default: return "https://api.openai.com"
        }
    }
    private static func endpointPath(adapter: String, appendV1: Bool) -> String {
        let versionPrefix = appendV1 ? "/v1" : ""
        switch adapter {
        case "anthropic": return versionPrefix + "/messages"
        case "openaiResponses": return versionPrefix + "/responses"
        case "openaiChat": return versionPrefix + "/chat/completions"
        default: return "/v1beta/models/"
        }
    }
    private static func parseNative(_ data: Data, adapter: String) -> String {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return "" }
        switch adapter {
        case "anthropic":
            let blocks = json["content"] as? [[String: Any]] ?? []
            return blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
        case "openaiResponses":
            if let outputText = json["output_text"] as? String, !outputText.isEmpty { return outputText }
            let items = json["output"] as? [[String: Any]] ?? []
            return items.flatMap { $0["content"] as? [[String: Any]] ?? [] }.compactMap { $0["text"] as? String }.joined(separator: "\n")
        case "openaiChat":
            let choices = json["choices"] as? [[String: Any]] ?? []
            return choices.compactMap { ($0["message"] as? [String: Any])?["content"] as? String }.joined(separator: "\n")
        case "gemini":
            let candidates = json["candidates"] as? [[String: Any]] ?? []
            return candidates.flatMap { ($0["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? [] }.compactMap { $0["text"] as? String }.joined(separator: "\n")
        default: return ""
        }
    }

    private static func searchIndependent(query: String, count: Int, provider: WebSearchSettings.Provider) async -> Result {
        do {
            var request: URLRequest
            switch provider {
            case .tavily:
                request = URLRequest(url: URL(string: "https://api.tavily.com/search")!)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: ["api_key": WebSearchSettings.apiKey, "query": query, "max_results": count, "search_depth": "basic"])
            case .brave:
                var components = URLComponents(string: "https://api.search.brave.com/res/v1/web/search")!
                components.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "count", value: String(count))]
                request = URLRequest(url: components.url!)
                request.setValue(WebSearchSettings.apiKey, forHTTPHeaderField: "X-Subscription-Token")
                request.setValue("application/json", forHTTPHeaderField: "Accept")
            case .exa:
                request = URLRequest(url: URL(string: "https://api.exa.ai/search")!)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue(WebSearchSettings.apiKey, forHTTPHeaderField: "x-api-key")
                request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "numResults": count, "contents": ["text": true]])
            case .none:
                return Result(output: "Error: no Search API selected.", success: false)
            }
            let (responseData, response) = try await perform(request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                return Result(output: "Error: Search API returned HTTP \(status). Check the provider and API key.", success: false)
            }
            let items = try decodeItems(responseData, provider: provider)
            guard !items.isEmpty else { return Result(output: "No search results found.", success: true) }
            let text = items.prefix(count).enumerated().map { index, item in
                "\(index + 1). \(item.title ?? "Untitled")\n\(item.url ?? "")\n\(item.content ?? item.description ?? "")"
            }.joined(separator: "\n\n")
            return Result(output: text, success: true)
        } catch {
            return Result(output: "Error: web search failed (\(error.localizedDescription)).", success: false)
        }
    }

    private static func decodeItems(_ data: Data, provider: WebSearchSettings.Provider) throws -> [SearchItem] {
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        switch provider {
        case .tavily:
            let results = json["results"] as? [[String: Any]] ?? []
            return results.map { SearchItem(title: $0["title"] as? String, url: $0["url"] as? String, content: $0["content"] as? String, description: nil) }
        case .brave:
            let web = json["web"] as? [String: Any] ?? [:]
            let results = web["results"] as? [[String: Any]] ?? []
            return results.map { SearchItem(title: $0["title"] as? String, url: $0["url"] as? String, content: nil, description: $0["description"] as? String) }
        case .exa:
            let results = json["results"] as? [[String: Any]] ?? []
            return results.map { SearchItem(title: $0["title"] as? String, url: $0["url"] as? String, content: $0["text"] as? String, description: nil) }
        case .none: return []
        }
    }

    /// `URLSession.data(for:)` is iOS 15+, so bridge the iOS 14-compatible
    /// completion-handler API instead.
    private static func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        try await withCheckedThrowingContinuation { continuation in
            URLSession.shared.dataTask(with: request) { data, response, error in
                if let error = error { continuation.resume(throwing: error); return }
                guard let data = data, let response = response else {
                    continuation.resume(throwing: URLError(.badServerResponse))
                    return
                }
                continuation.resume(returning: (data, response))
            }.resume()
        }
    }
}
