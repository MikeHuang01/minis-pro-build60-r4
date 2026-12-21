import Foundation

/// Parses only the persisted, terminal `Sources:` block emitted by
/// `WebSearchPolicy.formatNative`; older stored tool-result strings work too.
enum WebSearchSources {
    struct Entry: Equatable {
        let title: String
        let url: URL
        var displayTitle: String { title.isEmpty ? (url.host ?? url.absoluteString) : title }
        var domain: String { url.host ?? url.absoluteString }
    }

    struct Parsed: Equatable {
        let body: String
        let entries: [Entry]
    }

    static func parse(_ text: String, maxEntries: Int = 8) -> Parsed? {
        let limit = min(maxEntries, 8)
        guard limit > 0 else { return nil }
        let lines = text.components(separatedBy: .newlines)
        guard let header = lines.lastIndex(where: { $0 == "Sources:" }),
              (header == 0 || lines[header - 1].isEmpty),
              lines[header...].dropFirst().contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            return nil
        }

        var seen = Set<String>()
        var entries: [Entry] = []
        var expectedNumber = 1
        for rawLine in lines[(header + 1)...] {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { return nil }
            guard let dot = line.firstIndex(of: "."),
                  line[..<dot].allSatisfy(\.isNumber),
                  let number = Int(line[..<dot]), number == expectedNumber else { return nil }
            expectedNumber += 1
            let payload = line[line.index(after: dot)...].trimmingCharacters(in: .whitespaces)
            let title: String
            let rawURL: String
            if let separator = payload.range(of: " — ") {
                title = String(payload[..<separator.lowerBound]).trimmingCharacters(in: .whitespaces)
                rawURL = String(payload[separator.upperBound...]).trimmingCharacters(in: .whitespaces)
            } else {
                title = ""
                rawURL = payload
            }
            guard let url = URL(string: rawURL),
                  let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  url.host != nil else { return nil }
            let key = url.absoluteString
            guard seen.insert(key).inserted else { continue }
            entries.append(Entry(title: title, url: url))
            if entries.count >= limit { return Parsed(body: lines[..<header].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), entries: entries) }
        }
        guard !entries.isEmpty else { return nil }
        let body = lines[..<header].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return Parsed(body: body, entries: entries)
    }
}
