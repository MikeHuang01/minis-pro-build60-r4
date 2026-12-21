// Standalone parser + source-contract harness for [R16 search source cards].
// Run with WebSearchSources.swift in the same swiftc invocation so this
// exercises the production Foundation-only parser directly.

import Foundation

var failures = 0
func check(_ label: String, _ condition: Bool) {
    if condition { print("  ✅ \(label)") }
    else { print("  ❌ \(label)"); failures += 1 }
}

let normal = WebSearchSources.parse("Answer text\n\nSources:\n1. Example — https://example.com/a")
check("normal title and URL", normal?.entries.first?.title == "Example"
      && normal?.entries.first?.url.absoluteString == "https://example.com/a")
check("source block body is kept verbatim", normal?.body == "Answer text")

let urlOnly = WebSearchSources.parse("Sources:\n1. https://example.org/path")
check("URL-only entry", urlOnly?.entries.first?.title == ""
      && urlOnly?.entries.first?.displayTitle == "example.org")

let multiple = WebSearchSources.parse("Sources:\n1. One — https://one.example/\n2. Two — http://two.example/")
check("multiple entries", multiple?.entries.count == 2)

let duplicate = WebSearchSources.parse("Sources:\n1. First — https://same.example/\n2. Second — https://same.example/")
check("duplicate URLs are removed", duplicate?.entries.count == 1)

check("non-http/https URL makes the block fall back", WebSearchSources.parse("Sources:\n1. javascript:alert(1)") == nil)
check("body mention is not a terminal source block", WebSearchSources.parse("Body says Sources:\nnot a citation") == nil)
check("missing Sources block", WebSearchSources.parse("just an old tool result") == nil)
check("old result falls back intact", WebSearchSources.parse("Old output\nwith normal text") == nil)

let tenSources = (1...10).map { "\($0). Source \($0) — https://site\($0).example/" }.joined(separator: "\n")
check("maximum is eight entries", WebSearchSources.parse("Sources:\n\(tenSources)")?.entries.count == 8)

// Compiled together with the production parser by the workflow step; the test
// runs from the repository root, so read the two source-contract inputs there.
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let toolLiveSheet = (try? String(contentsOf: root.appendingPathComponent("src/ios/Views/Chat/ToolLiveSheet.swift"), encoding: .utf8)) ?? ""
let parser = (try? String(contentsOf: root.appendingPathComponent("src/ios/Views/Chat/AIChatView/Support/WebSearchSources.swift"), encoding: .utf8)) ?? ""
check("rendering is scoped to web_search tool results", toolLiveSheet.contains("cmd == \"web_search\"")
      && toolLiveSheet.contains("WebSearchSources.parse(block.content)"))
check("cards use Link with validated parsed URL", toolLiveSheet.contains("Link(destination: source.url)")
      && parser.contains("[\"http\", \"https\"].contains(scheme)"))

print(failures == 0 ? "\n✅ ALL PASS" : "\n❌ \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
