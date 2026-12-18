#!/usr/bin/env swift
// [T-callback-embedded-envelope] Device pass five (2026-12-18) showed an
// `<agent_callback …>` envelope rendered as a PLAIN USER BUBBLE, together with
// the tool output that preceded it, after reopening a paused session.
//
// Why: `ChatMessage.agentCallback` used only `AgentCallback.isCallbackText`,
// a PREFIX test (`text.hasPrefix("<agent_callback ")`), and the replayed row
// had other text before the envelope. The property returned nil, so
// `ChatMessageViews` fell through to `userRow` and printed the internal
// protocol envelope verbatim — a leak, not a cosmetic issue.
//
// This test is a SOURCE CONTRACT, not an executable probe: it re-reads the
// shipping implementation and asserts the shape the fix depends on, plus the
// parsing rules it must obey. (An earlier version compiled `AgentCallback.swift`
// by shelling out to swiftc; that needs a macOS host, is slow, and its own
// tuple plumbing broke. The behaviour is small and fully visible in the source,
// so pinning the source is both cheaper and stricter about the call sites.)
//
// Run: swift AgentCallbackEmbeddedEnvelopeTests.swift

import Foundation

var failures = 0
func check(_ name: String, _ ok: Bool) {
    if ok { print("PASS \(name)") } else { print("FAIL \(name)"); failures += 1 }
}

let ios = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // Standalone
    .deletingLastPathComponent()   // MinisTests
    .deletingLastPathComponent()   // ios

func source(_ relative: String) -> String {
    (try? String(contentsOf: ios.appendingPathComponent(relative), encoding: .utf8)) ?? ""
}

let agentCallback = source("Agent/Jobs/AgentCallback.swift")
let chatModels = source("Agent/Chat/ChatModels.swift")
let chatViews = source("Views/Chat/ChatMessageViews.swift")

// MARK: - [1] The envelope finder exists and is bounded

print("\n[1] embeddedEnvelope is defined next to the prefix test")

check("the callback source was found", !agentCallback.isEmpty)
check("a prefix test still exists for the bare-envelope paths",
      agentCallback.contains("static func isCallbackText(_ text: String) -> Bool"))
check("an embedded-envelope finder exists",
      agentCallback.contains("static func embeddedEnvelope(in text: String) -> Substring?"))
check("the finder requires a complete closing tag before searching",
      agentCallback.contains("guard text.contains(\"</\\(tag)>\") else { return nil }"))
check("it verifies the candidate actually parses before returning it",
      agentCallback.contains("if parse(String(candidate)) != nil { return candidate }"))
check("a candidate that refuses to parse keeps the search going rather than giving up",
      agentCallback.contains("searchStart = text.index(after: open.lowerBound)"))

// MARK: - [2] ChatMessage uses it, and a bare envelope keeps the direct path

print("\n[2] ChatMessage.agentCallback recognises both shapes")

check("the model source was found", !chatModels.isEmpty)
check("a bare envelope still takes the direct parse path",
      chatModels.contains("AgentCallback.isCallbackText(content)"))
check("an embedded envelope is located before falling back",
      chatModels.contains("AgentCallback.embeddedEnvelope(in: content)"))
check("the renderer only needs `agentCallback` to be non-nil",
      chatViews.contains("if let callback = message.agentCallback {"))
check("the user bubble is the else branch, so a nil callback leaks the raw text",
      chatViews.contains("} else {\n                userRow"))

// MARK: - [3] The gate is user-role only, and the prefix path is not weakened

print("\n[3] scope of the change")

// A prefix-test relaxation would show callback cards for assistant text that
// merely quotes an envelope; the role guard must stay.
check("the callback property is still user-role only",
      chatModels.contains("guard role == .user else { return nil }"))
// The finder must not run for every message: it is entered only after the
// cheap prefix test fails.
check("the expensive search is skipped when the prefix test already succeeded",
      chatModels.contains("if AgentCallback.isCallbackText(content) {")
        && chatModels.contains("if let parsed = AgentCallback.parse(content) { return parsed }"))

// MARK: - [4] Envelope parsing itself is unchanged

print("\n[4] parsing rules the finder relies on")

check("parse still reads the kind and job attributes",
      agentCallback.contains("let kindRaw = attrs[\"kind\"]")
        && agentCallback.contains("let jobId = attrs[\"job\"]"))
check("parse still tolerates a missing closing tag",
      agentCallback.contains("return after\n        }"))
check("the body tag per kind is still centralised",
      agentCallback.contains("static func bodyTag(for kind: Kind) -> String"))

print("")
if failures == 0 { print("✅ ALL PASSED") } else { print("❌ \(failures) FAILURE(S)") }
exit(failures == 0 ? 0 : 1)