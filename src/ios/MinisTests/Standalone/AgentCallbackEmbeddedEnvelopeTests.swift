#!/usr/bin/env swift
// [T-callback-embedded-envelope] Device pass five (2026-12-18) showed an
// `<agent_callback …>` envelope rendered as a PLAIN USER BUBBLE, with the tool
// output that preceded it, after reopening a paused session.
//
// Why: `ChatMessage.agentCallback` used only `AgentCallback.isCallbackText`,
// a PREFIX test (`text.hasPrefix("<agent_callback ")`), and the replayed row
// had other text before the envelope. The property returned nil, so
// `ChatMessageViews` fell through to `userRow` and printed the internal
// protocol envelope verbatim — a leak, not a cosmetic issue.
//
// This pins the two facts the fix depends on:
//   [1] `embeddedEnvelope(in:)` finds a well-formed envelope that does not
//       start at offset 0, and returns only the envelope (not the leading
//       output text).
//   [2] It refuses text that merely mentions the tag without a complete,
//       parseable envelope — prose and leftover tool output must not be
//       swallowed.
//
// Pure string logic: the app cannot link for the simulator (`libish_emu.a` is
// device-arm64 only), so the shipping `AgentCallback` source is compiled here
// with tiny stubs for the only two app symbols it touches at parse time:
// `HelperModelIdentity` and `AppLocalized`.
//
// Run: swift AgentCallbackEmbeddedEnvelopeTests.swift

import Foundation

// MARK: - Stubs for the two app symbols AgentCallback.parse reaches

struct HelperModelIdentity {
    init(payload: [String: Any]) {}
}

func AppLocalized(_ key: String, comment: String? = nil) -> String { key }

// MARK: - The shipping source, verbatim

private func appSourceRoot() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // Standalone
        .deletingLastPathComponent()   // MinisTests
        .deletingLastPathComponent()   // ios
}

var failures = 0
func check(_ name: String, _ ok: Bool) {
    if ok { print("PASS \(name)") } else { print("FAIL \(name)"); failures += 1 }
}

// compile-and-run the real implementation through swiftc in a temp dir,
// because evaluating it in-process would require the whole app graph.
func runRealImplementation(_ probes: [(String, String, String)]) -> [(String, Bool)] {
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("callextest-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }

    let agentCallback = appSourceRoot()
        .appendingPathComponent("Agent/Jobs/AgentCallback.swift")
    guard let source = try? String(contentsOf: agentCallback, encoding: .utf8) else {
        print("FAIL could not read AgentCallback.swift")
        failures += 1
        return []
    }

    var stubs = """
    import Foundation

    struct HelperModelIdentity {
        init(payload: [String: Any]) {}
    }

    func AppLocalized(_ key: String, comment: String? = nil) -> String { key }

    """
    // The shipping file declares the type; drop the stub above if it collides.
    stubs += source

    let main = """
    import Foundation

    let probes: [(String, String)] = \(probes.map { "(\"\($0.0)\", \"\($0.1)\")" }.joined(separator: ", "))

    for (label, text) in probes {
        let envelope = AgentCallback.embeddedEnvelope(in: text)
        print("RESULT\\t\\(label)\\t\\(envelope == nil ? "nil" : "found")")
        if let envelope { print("SLICE\\t\\(label)\\t\\(String(envelope).count)") }
    }

    """
    try? stubs.write(to: tmp.appendingPathComponent("AgentCallback.swift"), atomically: true, encoding: .utf8)
    try? main.write(to: tmp.appendingPathComponent("main.swift"), atomically: true, encoding: .utf8)

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
    process.arguments = ["swiftc", "-O",
                         tmp.appendingPathComponent("AgentCallback.swift").path,
                         tmp.appendingPathComponent("main.swift").path,
                         "-o", tmp.appendingPathComponent("probe").path]
    let errPipe = Pipe()
    process.standardError = errPipe
    process.standardOutput = Pipe()
    do { try process.run() } catch {
        print("FAIL could not launch swiftc: \(error)")
        failures += 1
        return []
    }
    process.waitUntilExit()
    if process.terminationStatus != 0 {
        let data = errPipe.fileHandleForReading.readDataToEndOfFile()
        print("FAIL swiftc: \(String(data: data, encoding: .utf8) ?? "")")
        failures += 1
        return []
    }

    let run = Process()
    run.executableURL = tmp.appendingPathComponent("probe")
    let outPipe = Pipe()
    run.standardOutput = outPipe
    try? run.run()
    run.waitUntilExit()
    let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""

    var results: [(String, Bool)] = []
    for line in out.split(separator: "\n") {
        let parts = line.split(separator: "\t")
        if parts.count >= 3, parts[0] == "RESULT" {
            results.append((String(parts[1]), parts[2] == "found"))
        }
    }
    return results
}

// MARK: - [1] An envelope preceded by ordinary text is still found

print("\n[1] embedded envelope, preceded by other text")

let rawEnvelope = """
<agent_callback kind="background" job="bg-24c417d5" title="用 MinisDev v2 构建 1.5.70" status="done" elapsed="1m46s">
<summary>Background task bg-24c417d5 has finished. Its output follows.</summary>
<output>ok</output>
</agent_callback>
"""

let prefixed = "am.pi: building package\nBuilt package: /tmp/x.deb\n\n" + rawEnvelope

let probes: [(String, String, String)] = [
    ("bare", rawEnvelope, "found"),
    ("prefixed", prefixed, "found"),
]
let results = runRealImplementation(probes)
for (label, expected) in probes {
    let got = results.first { $0.0 == label }
    check("\(label): embeddedEnvelope \(expected)", got?.1 == (expected == "found"))
}

// MARK: - [2] Text without a complete envelope is refused

print("\n[2] refuses text that only mentions the tag")

let notEnvelopes: [(String, String)] = [
    ("plain prose", "The agent_callback tag is documented in AgentCallback.swift."),
    ("unclosed", "ok</output>\n<agent_callback kind=\"finished\" job=\"j\">\n<result>partial"),
    ("leading only", "</agent_callback>"),
]
let refused = runRealImplementation(notEnvelopes.map { ($0.0, $0.1) })
for (label, _) in notEnvelopes {
    let got = refused.first { $0.0 == label }
    check("\(label): refused", got?.1 == false)
}

// MARK: - [3] The shipping call sites use it

print("\n[3] the fix is wired where the bug was")

let models = appSourceRoot().appendingPathComponent("Agent/Chat/ChatModels.swift")
let modelsSource = (try? String(contentsOf: models, encoding: .utf8)) ?? ""
check("ChatMessage.agentCallback recognises an embedded envelope",
      modelsSource.contains("AgentCallback.embeddedEnvelope(in: content)"))
check("a bare envelope still takes the direct parse path",
      modelsSource.contains("AgentCallback.isCallbackText(content)"))
let callbacks = appSourceRoot().appendingPathComponent("Agent/Jobs/AgentCallback.swift")
let callbacksSource = (try? String(contentsOf: callbacks, encoding: .utf8)) ?? ""
check("embeddedEnvelope is defined next to isCallbackText",
      callbacksSource.contains("static func embeddedEnvelope(in text: String) -> Substring?"))
check("it verifies the candidate parses before returning it",
      callbacksSource.contains("if parse(String(candidate)) != nil { return candidate }"))

print("")
if failures == 0 { print("✅ ALL PASSED") } else { print("❌ \(failures) FAILURE(S)") }
exit(failures == 0 ? 0 : 1)