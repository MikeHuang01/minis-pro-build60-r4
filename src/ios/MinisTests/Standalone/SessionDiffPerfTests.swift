#!/usr/bin/env swift
// macOS: swift src/ios/MinisTests/Standalone/SessionDiffPerfTests.swift
// Compile the production session type, row comparator and Combine invalidation
// pipeline and VM hooks; substitute test inputs for UIKit and SwiftUI.
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let coordinator = "Agent/MessageList/CollectionViewMessageListV3/Coordinator/MessageListV3Coordinator"
func read(_ path: String) throws -> String {
    try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
}
func section(_ text: String, _ start: String, _ end: String) -> String {
    guard let a = text.range(of: start),
          let b = text.range(of: end, range: a.upperBound..<text.endIndex) else {
        fatalError("Missing production section: \(start)")
    }
    return String(text[a.lowerBound..<b.lowerBound])
}
let model = section(try read("Agent/Chat/ChatStoreModels.swift"), "struct ChatSession:", "/// A user-created folder")
let row = section(try read("Views/ContentView/Sidebar/SessionRow.swift"),
                  "static func == (lhs: SessionRow, rhs: SessionRow)", "let session: ChatSession")
let streaming = try read(coordinator + "+Streaming.swift")
let refresh = section(streaming, "enum MessageListRefresh {", "extension CollectionViewMessageListV3.Coordinator")
let bindings = try read(coordinator + "+Bindings.swift")
let hooks = section(bindings, "vm.captureViewportSnapshot = {", "// 1b. Retry truncation signal")
let rebind = section(bindings, "func rebindViewModelIfNeeded(", "func bindViewModel(")
precondition(rebind.contains("viewModelBindingGeneration = UUID()"))
precondition(!rebind.contains(".captureViewportSnapshot = nil") && !rebind.contains(".onStreamingUIUpdatesResumed = nil"))
precondition(bindings.contains("MessageListRefresh.coalesced(vm.$messages)"))
precondition(bindings.contains("MessageListRefresh.coalesced(vm.scrollToBottomSignal)"))
precondition(streaming.contains("MessageListRefresh.coalesced(message.objectWillChange)"))
precondition(streaming.contains("lastMessageBlockCountSub = message.$blocks"))
precondition(model.contains("a == b || memcmp(a, b, left.count) == 0"))
let harness = """
import Foundation
import Combine
\(model)
struct SessionRow: Equatable {
    var session: ChatSession
    var isHighlighted = false
    var highlightQuery: String?
    var matchSnippet: String?
    var isActiveOverride: Bool?
    var isSuspendedOverride: Bool?
    \(row)
}
\(refresh)
struct AppLogger { let category: String; func info(_ text: String) {} }
final class TestVM {
    var isProcessing = true
    var captureViewportSnapshot: (() -> Int?)?
    var onStreamingUIUpdatesResumed: (() -> Void)?
}
final class TestCoordinator {
    weak var vm: TestVM?
    var viewModelBindingGeneration = UUID()
    var hasPendingSnapshot = true
    var flushes = 0
    var captures = 0
    func captureViewportSnapshot() -> Int? { captures += 1; return captures }
    func flushPendingSnapshotIfNeeded(caller: String) {
        precondition(Thread.isMainThread && caller == "suspend-resume")
        flushes += 1
        hasPendingSnapshot = false
    }
    func bind(_ vm: TestVM) {
        self.vm = vm
        viewModelBindingGeneration = UUID()
        let bindingGeneration = viewModelBindingGeneration
        \(hooks)
    }
}
""" + "\n" + #"""
let now = Date(timeIntervalSince1970: 17)
func make(_ id: String, _ text: String?, model: String = "m", created: Date = now) -> ChatSession {
    ChatSession(id: id, title: "title", category: nil, modelId: model,
                createdAt: created, updatedAt: now, lastMessage: text)
}
let prefix = String(repeating: "长文本👩🏽‍💻\u{0}e\u{301}", count: 16_384)
let original = make("A", prefix + "X")
let same = make("A", String(decoding: Array((prefix + "X").utf8), as: UTF8.self))
let edited = make("A", prefix + "Y")
precondition(original == same && original.hashValue == same.hashValue)
precondition(original != edited && Set([original, same, edited]).count == 2)
precondition(SessionRow(session: original) != SessionRow(session: edited))
precondition(make("A", nil) != make("A", ""))
precondition(original != make("A", original.lastMessage, model: "other"))
precondition(original != make("A", original.lastMessage, created: .distantPast))
var changed = original
changed.parentToolUseId = "child"
precondition(changed != original)
let nfc = make("A", prefix + "é")
let nfd = make("A", prefix + "e\u{301}")
precondition(nfc == nfd && SessionRow(session: nfc) == SessionRow(session: nfd))
var row = SessionRow(session: original)
row.isActiveOverride = true
precondition(row != SessionRow(session: original))
row.isActiveOverride = nil
row.matchSnippet = prefix + "a"
var row2 = row
row2.matchSnippet = prefix + "b"
precondition(row != row2)
let many = (0..<4_000).map { make(String($0), original.lastMessage) }
var reordered = many
reordered.swapAt(0, 1)
precondition(many != reordered)
var refreshed = many
refreshed[3999].lastMessage = edited.lastMessage
precondition(many != refreshed)

// Synchronous bursts must produce a single next-turn invalidation. A second
// subscriber must not steal the first subscriber's gate. A reentrant write
// must create a second pass, and cancelling A must not affect B.
let a = PassthroughSubject<Void, Never>()
let b = PassthroughSubject<Void, Never>()
let events = MessageListRefresh.coalesced(a)
var seen: [Int] = [], other = 0, bTicks = 0, stale = 0, latest = 0
let first = events.sink { _ in
    precondition(Thread.isMainThread)
    seen.append(latest)
    if seen.count == 1 { latest += 1; a.send() }
}
let second = events.sink { _ in other += 1 }
let obsolete = events.sink { _ in stale += 1 }
let next = MessageListRefresh.coalesced(b).sink { _ in bTicks += 1 }
for i in 1...1_000 { latest = i; a.send(); b.send() }
obsolete.cancel()
precondition(seen.isEmpty && bTicks == 0)
func drain() {
    var done = false
    DispatchQueue.main.async { DispatchQueue.main.async { done = true } }
    let limit = Date().addingTimeInterval(3)
    while !done && Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    precondition(done)
}
drain()
precondition(seen == [1_000, 1_001] && (1...2).contains(other) && stale == 0 && bTicks == 1)
first.cancel(); second.cancel()
a.send(); b.send(); drain()
precondition(seen.count == 2 && stale == 0 && bTicks == 2)
next.cancel()

// Run the actual installed closures, including a main-queue work item that
// was already scheduled from a background thread before A → B → A.
let c = TestCoordinator(), vmA = TestVM(), vmB = TestVM()
c.bind(vmA)
let oldCapture = vmA.captureViewportSnapshot!, oldResume = vmA.onStreamingUIUpdatesResumed!
precondition(oldCapture() == 1)
let enqueued = DispatchSemaphore(value: 0)
DispatchQueue.global().async { oldResume(); enqueued.signal() }
precondition(enqueued.wait(timeout: .now() + 3) == .success)
c.bind(vmB)
oldResume()
precondition(oldCapture() == nil && c.captures == 1 && c.flushes == 0)
c.bind(vmA)
drain()
precondition(oldCapture() == nil && c.flushes == 0 && c.hasPendingSnapshot)
vmA.onStreamingUIUpdatesResumed?()
precondition(c.flushes == 1 && vmA.captureViewportSnapshot?() == 2)
weak var releasedVM: TestVM?
do {
    let temporary = TestVM()
    releasedVM = temporary
    c.bind(temporary)
}
precondition(releasedVM == nil)
weak var releasedOwner: TestCoordinator?
do {
    let temporary = TestCoordinator()
    releasedOwner = temporary
    temporary.bind(vmB)
}
precondition(releasedOwner == nil && vmB.captureViewportSnapshot?() == nil)
vmB.onStreamingUIUpdatesResumed?()

final class Sessions: ObservableObject { @Published var values: [ChatSession] = [] }
let home = Sessions()
var snapshots: [[ChatSession]] = []
let sub = MessageListRefresh.coalesced(home.$values).sink { _ in snapshots.append(home.values) }
home.values = [original, nfc]; home.values = [edited, nfc]; drain()
precondition(snapshots == [[edited, nfc]])
home.values = [original, nfc]; drain()
precondition(snapshots.count == 2 && snapshots.last == [original, nfc])
home.values = []; drain()
precondition(snapshots.count == 3 && snapshots.last?.isEmpty == true)
sub.cancel()
print("PASS: exact session and row equality; 4,000 sessions; burst, retry, switch, cancellation, trailing updates")
"""#
let file = FileManager.default.temporaryDirectory.appendingPathComponent("SessionDiff-\(UUID()).swift")
try harness.write(to: file, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: file) }
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
process.arguments = ["swift", file.path]
try process.run()
process.waitUntilExit()
if process.terminationStatus != 0 { exit(1) }
