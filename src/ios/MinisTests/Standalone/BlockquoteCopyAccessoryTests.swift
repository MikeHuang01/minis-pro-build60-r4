#!/usr/bin/env swift
// [T-blockquote-copy-accessory] A rendered Markdown blockquote (the `>` quote
// with the thin leading bar) carries a copy control at its TOP-RIGHT, in the
// same slot the code-block card and the agent result card put theirs.
//
// What this pins, without building the app:
//   [1] Metrics: the button origin is top-right, lifted above the first-line
//       centre, inside the view, and the gutter it reserves equals the button
//       width — the renderer and text view cannot disagree about the icon slot.
//   [2] The renderer reserves that gutter on the OUTERMOST quote's first
//       paragraph only, and never on a paragraph that is really an attachment.
//   [3] The text view places one control per outermost quote, lifts it above the
//       quote's first-line centre, tears it down when no quote is left, suppresses it
//       for share/export snapshots, and copies ONLY that quote's range through
//       the module's single plain-text choke point.
//   [4] Nothing that already existed regressed: the code-block copy button, the
//       agent Result card's copy, and a plain paragraph gaining no copy row.
//
// Run: swift src/ios/MinisTests/Standalone/BlockquoteCopyAccessoryTests.swift
// The maths in [1] is compiled; the rest is a source contract, because the
// harness has no UIKit and these files import it.
import Foundation

let ios = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
func source(_ path: String) -> String {
    (try? String(contentsOf: ios.appendingPathComponent(path), encoding: .utf8))?
        .replacingOccurrences(of: "\r\n", with: "\n") ?? ""
}
var failures = 0
func check(_ label: String, _ ok: Bool) {
    print(ok ? "PASS \(label)" : "FAIL \(label)")
    if !ok { failures += 1 }
}

let accessory = source("Views/Chat/Markdown/TextKit/SelectableMarkdownTextView+BlockquoteAccessory.swift")
let bars = source("Views/Chat/Markdown/TextKit/SelectableMarkdownTextView+BlockquoteBars.swift")
let theme = source("Views/Chat/Markdown/Support/MarkdownTheme.swift")
let textView = source("Views/Chat/Markdown/TextKit/SelectableMarkdownTextView.swift")
let layout = source("Views/Chat/Markdown/TextKit/SelectableMarkdownTextView+Layout.swift")
let attach = source("Views/Chat/Markdown/TextKit/SelectableMarkdownTextView+AttachmentViews.swift")
let bridge = source("Views/Chat/Markdown/Bridge/SelectableMarkdownView.swift")
let renderer = source("Views/Chat/Markdown/Rendering/MarkdownNSRenderer.swift")
let codeBlock = source("Views/Chat/Markdown/Attachments/CodeBlockAttachment.swift")
let helper = source("Views/Chat/HelperBlockView.swift")
let plainBlock = source("Views/Chat/AssistantBlockView.swift")

// MARK: [1] Metrics — compiled from the real source block.

guard let metricsStart = accessory.range(of: "enum BlockquoteAccessoryMetrics {"),
      let metricsEnd = accessory.range(of: "\n// MARK: - Quotes", range: metricsStart.upperBound..<accessory.endIndex) else {
    print("FAIL BlockquoteAccessoryMetrics block not found")
    exit(1)
}
// Everything from the enum up to the next section marker, minus the blank line
// that precedes it. The block closes with the enum's own brace, which sits
// before that marker.
var metricsBlock = String(accessory[metricsStart.lowerBound..<metricsEnd.lowerBound])
while metricsBlock.hasSuffix("\n") { metricsBlock.removeLast() }
check("metrics block extracted from the real source", metricsBlock.hasSuffix("}"))

let harness = """
import Foundation
import CoreGraphics

\(metricsBlock)

func report(_ key: String, _ value: Any) { print("R \\(key)=\\(value)") }

// Wide column, with enough room above the first line for a full 10pt lift.
let wide: CGFloat = 700
let inset: CGFloat = 4

if let o = BlockquoteAccessoryMetrics.origin(containerWidth: wide, firstLineMidY: 40,
                                             insetLeft: 0, insetTop: inset) {
    report("wide.x", o.x)
    report("wide.y", o.y)
} else {
    report("wide.x", "nil")
    report("wide.y", "nil")
}
report("size", BlockquoteAccessoryMetrics.buttonSize)
report("gutter", BlockquoteAccessoryMetrics.gutter)
report("verticalOffset", BlockquoteAccessoryMetrics.verticalOffset)
report("iconSize", BlockquoteAccessoryMetrics.iconPointSize)

// Right edge of the button must land exactly on the container's right edge.
if let o = BlockquoteAccessoryMetrics.origin(containerWidth: wide, firstLineMidY: 40,
                                             insetLeft: 0, insetTop: inset) {
    report("wide.rightEdge", o.x + BlockquoteAccessoryMetrics.buttonSize)
}

// Regular geometry: the button moves up 10pt from its former first-line-centred
// origin, with no image-only compensation needed.
if let o = BlockquoteAccessoryMetrics.origin(containerWidth: wide, firstLineMidY: 40,
                                             insetLeft: 0, insetTop: inset) {
    report("wide.midOffset", o.y + BlockquoteAccessoryMetrics.buttonSize / 2 - (40 + inset))
    report("wide.iconOffset", BlockquoteAccessoryMetrics.iconVerticalOffset(firstLineMidY: 40,
                                                                            insetTop: inset))
}

// A one-line quote near the top keeps its entire 44pt hit frame on-screen; the
// visible icon receives the clamped portion of its 10pt lift.
if let o = BlockquoteAccessoryMetrics.origin(containerWidth: wide, firstLineMidY: 6,
                                             insetLeft: 0, insetTop: inset) {
    report("top.y", o.y)
    report("top.iconOffset", BlockquoteAccessoryMetrics.iconVerticalOffset(firstLineMidY: 6,
                                                                            insetTop: inset))
}

// If the frame has only 2pt of headroom, it uses those 2pt and shifts the icon
// by the remaining 8pt, preserving a full 10pt visual move.
if let o = BlockquoteAccessoryMetrics.origin(containerWidth: wide, firstLineMidY: 20,
                                             insetLeft: 0, insetTop: inset) {
    report("partial.y", o.y)
    report("partial.frameMove", max(0, inset + 20 - BlockquoteAccessoryMetrics.buttonSize / 2) - o.y)
    report("partial.iconOffset", BlockquoteAccessoryMetrics.iconVerticalOffset(firstLineMidY: 20,
                                                                                insetTop: inset))
}

// Too narrow for an icon: no control, quote keeps full width.
report("narrow.nil", BlockquoteAccessoryMetrics.origin(containerWidth: 120,
        firstLineMidY: 20, insetLeft: 0, insetTop: inset) == nil)

// A left inset (never used today, but the arithmetic must honour it).
if let o = BlockquoteAccessoryMetrics.origin(containerWidth: wide, firstLineMidY: 40,
                                             insetLeft: 8, insetTop: inset) {
    report("inset.x", o.x)
}
"""

func run(_ exe: String, _ args: [String]) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    do { try p.run() } catch { return (-1, "\(error)") }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}

// The arithmetic is pinned by compiling the REAL metrics block. Without a
// compiler this degrades to an explicit SKIP, never to a silent pass.
let swiftc = "/usr/bin/swiftc"
if FileManager.default.isExecutableFile(atPath: swiftc) {
    let tag = UUID().uuidString
    let harnessPath = FileManager.default.temporaryDirectory
        .appendingPathComponent("BlockquoteMetrics-\(tag).swift")
    let bin = FileManager.default.temporaryDirectory
        .appendingPathComponent("BlockquoteMetrics-\(tag)")
    try harness.write(to: harnessPath, atomically: true, encoding: .utf8)
    let (compileCode, compileOut) = run(swiftc, [harnessPath.path, "-o", bin.path])
    if compileCode != 0 {
        print(compileOut)
        check("metrics harness compiles", false)
    } else {
        check("metrics harness compiles", true)
        let (rc, printed) = run(bin.path, [])
        check("metrics harness runs", rc == 0)
        var values: [String: String] = [:]
        for line in printed.split(separator: "\n") where line.hasPrefix("R ") {
            let body = line.dropFirst(2)
            let parts = body.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2 { values[String(parts[0])] = String(parts[1]) }
        }
        let box = Double(values["size"] ?? "NaN") ?? .nan
        let gutter = Double(values["gutter"] ?? "NaN") ?? .nan
        let iconSize = Double(values["iconSize"] ?? "NaN") ?? .nan
        let x = Double(values["wide.x"] ?? "NaN") ?? .nan
        let y = Double(values["wide.y"] ?? "NaN") ?? .nan
        let right = Double(values["wide.rightEdge"] ?? "NaN") ?? .nan
        let midOffset = Double(values["wide.midOffset"] ?? "NaN") ?? .nan
        let iconOffset = Double(values["wide.iconOffset"] ?? "NaN") ?? .nan
        let verticalOffset = Double(values["verticalOffset"] ?? "NaN") ?? .nan
        let topIconOffset = Double(values["top.iconOffset"] ?? "NaN") ?? .nan
        let partialY = Double(values["partial.y"] ?? "NaN") ?? .nan
        let partialFrameMove = Double(values["partial.frameMove"] ?? "NaN") ?? .nan
        let partialIconOffset = Double(values["partial.iconOffset"] ?? "NaN") ?? .nan
        let topY = Double(values["top.y"] ?? "NaN") ?? .nan
        let insetX = Double(values["inset.x"] ?? "NaN") ?? .nan

        check("button is 44pt square (Apple HIG touch target)", box == 44)
        check("reserved gutter equals the button width", gutter == box)
        check("visible icon is more restrained than the previous 12pt glyph", iconSize == 11)
        check("button sits 10pt above the former first-line-centred position", x == 700 - box && y == 4 + 40 - box / 2 - 10)
        check("button's right edge is the container's right edge", right == 700)
        check("button frame moves upward by 10pt when there is room", midOffset == -10 && verticalOffset == 10)
        check("normal placement needs no image-only compensation", iconOffset == 0)
        check("a near-top one-line quote stays on-screen and shifts its icon 10pt", topY == 0 && topIconOffset == 10)
        check("partial headroom combines frame and icon movement", partialY == 0 && partialFrameMove == 2 && partialIconOffset == 8)
        check("a quote too narrow for an icon gets no control", values["narrow.nil"] == "true")
        check("an inset container shifts the button by that inset", insetX == 8 + 700 - box)
    }
    try? FileManager.default.removeItem(at: harnessPath)
    try? FileManager.default.removeItem(at: bin)
} else {
    print("SKIP compiled metrics check — no \(swiftc) on this host")
}

// MARK: [2] The renderer reserves the gutter.

check("renderer knows the gutter constant",
      renderer.contains("BlockquoteAccessoryMetrics.gutter"))
check("tailIndent is negative (a trailing-margin inset, per Apple)",
      renderer.contains("style.tailIndent = -BlockquoteAccessoryMetrics.gutter"))
check("gutter applies to the OUTERMOST quote only",
      renderer.contains("if newDepth == 1 {") && renderer.contains("applyBlockquoteCopyGutter(to: result, in: fullRange)"))
check("gutter applies to the quote's first paragraph",
      renderer.contains("text.paragraphRange(for: NSRange(location: range.location, length: 0))"))
check("a block attachment does not get truncated",
      renderer.contains("guard !hasAttachment else { return }"))
check("a whitespace-only paragraph does not get truncated",
      renderer.contains("CharacterSet.whitespacesAndNewlines.contains($0)"))
check("each top-level quote records its own range, so grouping is explicit",
      renderer.contains("result.addAttribute(.blockquoteQuoteRange,")
      && theme.contains("static let blockquoteQuoteRange")
      && accessory.contains("textStorage.enumerateAttribute(.blockquoteQuoteRange"))
// Device regression (2026-12-18): a quote after ordinary paragraphs put its
// copy button over the preamble. The renderer stamped block-local ranges; only
// a final-message rebase makes both the layout anchor and copied range global.
check("renderer rebases every blockquote range onto final-message coordinates",
      renderer.contains("let rawResult = renderBlockSequence(blocks, listDepth: 0, quoteDepth: 0, tightSpacing: false).attributed")
      && renderer.contains("let result = normalizeBlockquoteQuoteRanges(in: rawResult)")
      && renderer.contains("private func normalizeBlockquoteQuoteRanges(in raw: NSAttributedString) -> NSAttributedString")
      && renderer.contains("mutable.enumerateAttribute(.blockquoteQuoteRange, in: fullRange, options: [])")
      && renderer.contains("mutable.addAttribute(.blockquoteQuoteRange,\n                                 value: NSValue(range: range),")
      && renderer.contains("range: range)"))

// MARK: [3] The text view places and uses the control.

check("one control per outermost quote",
      accessory.contains("let quotes = blockquoteQuotes()"))
check("the recorded quote range is the copy range (nested quotes included)",
      accessory.contains("quotes.append(BlockquoteQuote(charRange: clamped")
      && !accessory.contains("filter { $0.depth == 1 }"))
check("control is lifted from the quote's first-line midpoint",
      accessory.contains("firstLineMidY: quote.firstLineMidY")
      && accessory.contains("verticalOffset: CGFloat = 10"))
check("no quote (or a narrow column) tears the controls down",
      accessory.contains("removeAllBlockquoteAccessories()")
      && accessory.contains("width >= BlockquoteAccessoryMetrics.minimumContainerWidth"))
check("copies through the module's single plain-text choke point",
      accessory.contains("SelectionTextExpander.expand("))
check("copies the quote's own range, not the whole reply",
      accessory.contains("in: quote.charRange")
      && !accessory.contains("UIPasteboard.general.string = rawMarkdown")
      && !accessory.contains("in: NSRange(location: 0,"))
check("copies only once per physical tap (debounced)",
      accessory.contains("timeIntervalSince(blockquoteCopyDebounceAt) > 0.3"))
check("gives short visual confirmation, like the code-block button",
      accessory.contains("CompatSymbol.resolve(\"checkmark\")")
      && accessory.contains("asyncAfter(deadline: .now() + 1.5)"))
check("the confirmation cannot land on a recycled control",
      accessory.contains("current == quoteIndex else { return }"))
check("control is a real 44pt subview, not a hidden gesture target",
      accessory.contains("button.frame = CGRect(x: entry.origin.x, y: entry.origin.y,")
      && accessory.contains("button.accessibilityIdentifier = \"blockquoteCopyButton\""))
check("visible icon follows top clamp without shrinking its 44pt hit frame",
      accessory.contains("BlockquoteAccessoryMetrics.iconVerticalOffset(")
      && accessory.contains("button.imageEdgeInsets = UIEdgeInsets(top: -iconOffset"))
check("a control's tag is its quote's index, so a skipped quote cannot shift it",
      accessory.contains("button.tag = entry.index")
      && !accessory.contains("button.tag = index"))
check("accessible label comes from the catalog",
      accessory.contains("button.accessibilityLabel = AppLocalized(\"Copy\")"))
check("a tap on the control is not treated as a blank tap",
      textView.contains("if pointHitsBlockquoteAccessory(point) {"))
check("control is suppressed in share/export snapshots",
      textView.contains("var blockquoteAccessorySuppressed = false")
      && bridge.components(separatedBy: "textView.blockquoteAccessorySuppressed = snapshotRendering").count - 1 == 2)
check("recycled views drop stale controls",
      attach.contains("removeAllBlockquoteAccessories()"))
check("controls are repositioned on every layout pass, including width changes",
      layout.components(separatedBy: "positionBlockquoteAccessories()").count - 1 == 2)
check("quote geometry is memoised, not recomputed per pass",
      textView.contains("var cachedBlockquoteQuotes: [BlockquoteQuote] = []")
      && textView.components(separatedBy: "cachedBlockquoteQuotesKey = nil").count - 1 == 2)
check("the existing blockquote bar drawing is left untouched",
      bars.contains("func addBarSpan(depth: Int, range: NSRange)")
      && !bars.contains("BlockquoteQuote")
      && !bars.contains("blockquoteQuotes"))

// MARK: [4] Nothing that already worked regressed.

check("the code-block card still has its own copy button",
      codeBlock.contains("copyButton.setImage(UIImage(systemName: CompatSymbol.resolve(\"doc.on.doc\")"))
check("the agent Result card still copies its result text",
      helper.contains("ResultCopyButton { Self.resultText(block) }"))
check("a plain assistant paragraph gained no copy row",
      !plainBlock.contains("blockquoteCopyButton")
      && !plainBlock.contains("AssistantTextCopy")
      && !plainBlock.contains("showsTextCopy"))

print(failures == 0 ? "BlockquoteCopyAccessoryTests passed" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
