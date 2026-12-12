#!/usr/bin/env python3
"""AttributedString -> Text migration for iOS 14 (branch ios14-compat).

`AttributedString` is iOS 15. Only three source files in the app actually use the
Swift type (the 240-odd grep hits were `NSAttributedString` and identifiers like
`cachedAttributedString`), so this is hand-written rather than scripted — the
three call sites each had a different reason for using it:

  ToolLiveSheet        link runs over shell output      -> Text runs, links lost
  ContentView          search-hit highlight background  -> Text runs, accent+bold
  InlineVoiceInputView number-segment tint              -> Text runs, tint kept

Text concatenation (`Text + Text`) is the iOS 13 API that survives on 14; the
only thing it cannot express is a per-run background colour, hence the highlight
change in ContentView.
"""

import sys

# ---------------------------------------------------------------------------
# 1. ToolLiveSheet: attributedShellLine -> Text
# ---------------------------------------------------------------------------

TOOL_OLD_START = "fileprivate func attributedShellLine(_ text: String) -> AttributedString {"
TOOL_OLD_END = "    return AttributedString(mutable)\n}\n"
TOOL_NEW = '''/// Shell output line with http(s) URLs picked out.
///
/// iOS 14 replacement for the `AttributedString` version: SwiftUI `Text` cannot
/// carry a `.link` run before iOS 15, so URLs are underlined and tinted but are
/// no longer tappable. The `.environment(\\.openURL)` handler in this file stays
/// in place for the iOS 15+ build, where the SDK's own AttributedString path
/// still routes taps through it. (On 14 nothing in this view creates a link
/// run, so the handler simply never fires from here.)
fileprivate func attributedShellLine(_ text: String) -> Text {
    let text = sanitizeForDisplay(text)
    guard !text.isEmpty else { return Text(verbatim: "") }
    guard let detector = _shellURLDetector else { return Text(verbatim: text) }
    let ns = text as NSString
    let matches = detector.matches(in: text, range: NSRange(location: 0, length: ns.length))
    guard !matches.isEmpty else { return Text(verbatim: text) }

    var result = Text(verbatim: "")
    var cursor = 0
    for m in matches {
        guard let url = m.url,
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { continue }
        // NSDataDetector fabricates http:// for bare domains like "github.com/foo",
        // which matches path fragments in shell output (e.g. "/Users/.../github.com/OpenMinis/...").
        // Require the matched substring itself to begin with an explicit http:// or https:// scheme.
        let matched = ns.substring(with: m.range)
        let lower = matched.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { continue }
        guard m.range.location >= cursor else { continue }
        let prefix = ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
        if !prefix.isEmpty { result = result + Text(verbatim: prefix) }
        result = result + Text(verbatim: matched).foregroundColor(.cyan).underline()
        cursor = m.range.location + m.range.length
    }
    if cursor < ns.length {
        result = result + Text(verbatim: ns.substring(with: NSRange(location: cursor, length: ns.length - cursor)))
    }
    return result
}
'''

# ---------------------------------------------------------------------------
# 2. ContentView: highlightedAttributedString -> Text
# ---------------------------------------------------------------------------

CV_CALL_OLD = """            Text(Self.highlightedAttributedString(text: text, query: query, baseColor: color))
                .font(font)"""
CV_CALL_NEW = """            Self.highlightedTextRun(text: text, query: query, baseColor: color)
                .font(font)"""

CV_BLOCK_START = "    /// Build a SwiftUI `AttributedString` with `backgroundColor` painted on"
CV_BLOCK_END = "        return attr\n    }\n"
CV_BLOCK_NEW = '''    /// Search-hit highlight for session rows.
    ///
    /// iOS 14 replacement for the `AttributedString` version: `Text` runs cannot
    /// carry a per-run background colour before iOS 15, so the hit is marked with
    /// the accent colour + semibold instead of `Color.accentColor.opacity(0.25)`
    /// behind the text. Same case-insensitive matching, same span boundaries
    /// (T-search-highlight 8edb74f2), different paint.
    private static func highlightedTextRun(text: String, query: String, baseColor: Color) -> Text {
        guard !query.isEmpty else { return Text(verbatim: text).foregroundColor(baseColor) }
        var result = Text(verbatim: "")
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let range = text.range(of: query, options: .caseInsensitive, range: searchStart..<text.endIndex) {
            let prefix = String(text[searchStart..<range.lowerBound])
            if !prefix.isEmpty {
                result = result + Text(verbatim: prefix).foregroundColor(baseColor)
            }
            result = result + Text(verbatim: String(text[range]))
                .foregroundColor(.accentColor)
                .bold()
            searchStart = range.upperBound
        }
        if searchStart < text.endIndex {
            result = result + Text(verbatim: String(text[searchStart...])).foregroundColor(baseColor)
        }
        return result
    }
'''

# ---------------------------------------------------------------------------
# 3. InlineVoiceInputView: highlightedUsageLine -> Text
# ---------------------------------------------------------------------------

VOICE_CALL_OLD = "            Text(Self.highlightedUsageLine(hint))"
VOICE_CALL_NEW = "            Self.highlightedUsageLine(hint)"

VOICE_BLOCK_START = "    static func highlightedUsageLine(_ hint: ContextUsageHint) -> AttributedString {"
VOICE_BLOCK_END = "        return attributed\n    }\n"
VOICE_BLOCK_NEW = '''    /// iOS 14 replacement for the `AttributedString` version: the tinted number
    /// segments are built as concatenated `Text` runs, which keeps the tint and
    /// the medium weight while the rest of the line inherits the row's
    /// `.secondary` style.
    static func highlightedUsageLine(_ hint: ContextUsageHint) -> Text {
        guard let tone = usageTint(for: hint.tier) else { return Text(verbatim: hint.text) }
        var result = Text(verbatim: "")
        var remaining = Substring(hint.text)
        for segment in hint.highlights {
            guard let range = remaining.range(of: segment) else { continue }
            let prefix = remaining[remaining.startIndex..<range.lowerBound]
            if !prefix.isEmpty { result = result + Text(verbatim: String(prefix)) }
            result = result + Text(verbatim: String(remaining[range]))
                .foregroundColor(tone)
                .font(.subheadline.weight(.medium))
            remaining = remaining[range.upperBound...]
        }
        if !remaining.isEmpty { result = result + Text(verbatim: String(remaining)) }
        return result
    }
'''


def replace_block(text, start_marker, end_marker, new_text, label):
    s = text.find(start_marker)
    if s < 0:
        print(f"SKIP {label}: start marker not found")
        return text, False
    e = text.find(end_marker, s)
    if e < 0:
        print(f"SKIP {label}: end marker not found")
        return text, False
    e += len(end_marker)
    return text[:s] + new_text + text[e:], True


def patch(path, edits):
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    ok = True
    for kind, payload in edits:
        if kind == "block":
            start, end, new, label = payload
            text, changed = replace_block(text, start, end, new, label)
            ok = ok and changed
        else:
            old, new, label = payload
            if text.count(old) != 1:
                print(f"SKIP {label}: expected 1 occurrence, found {text.count(old)}")
                ok = False
                continue
            text = text.replace(old, new)
    if ok:
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(text)
        print(f"OK   {path}")
    return ok


def main():
    root = "src/ios/"
    results = []

    results.append(patch(root + "Views/Chat/ToolLiveSheet.swift", [
        ("block", (TOOL_OLD_START, TOOL_OLD_END, TOOL_NEW, "attributedShellLine")),
        ("edit", ("Text(attributedShellLine(text))", "attributedShellLine(text)", "call 1")),
        ("edit", ("Text(attributedShellLine(chunk.text))", "attributedShellLine(chunk.text)", "call 2")),
    ]))

    results.append(patch(root + "Views/ContentView.swift", [
        ("edit", (CV_CALL_OLD, CV_CALL_NEW, "highlightedText call")),
        ("block", (CV_BLOCK_START, CV_BLOCK_END, CV_BLOCK_NEW, "highlightedAttributedString")),
    ]))

    results.append(patch(root + "Views/Chat/Voice/InlineVoiceInputView.swift", [
        ("edit", (VOICE_CALL_OLD, VOICE_CALL_NEW, "statusLineText call")),
        ("block", (VOICE_BLOCK_START, VOICE_BLOCK_END, VOICE_BLOCK_NEW, "highlightedUsageLine")),
    ]))

    sys.exit(0 if all(results) else 1)


if __name__ == "__main__":
    main()
