#!/usr/bin/env python3
"""Count iOS-15+ API usages in a source tree (before/after the iOS 14 port).

    python3 tools/ios14_audit.py <root> [--json]

Counts *occurrences* (not lines) so a single line with two hits counts twice.
Comment-only lines are skipped, which matters: this codebase discusses these
APIs in prose a lot and a naive grep over-counts by ~15%.

The `type-level` patterns (AttributedString) ignore identifiers that merely end
in the same name (`cachedAttributedString`) and `NSAttributedString`, both of
which are iOS 13-safe.
"""

import json
import os
import re
import sys

SKIP = ("MinisTests", "MinisUITests", "Vendor", "Preview Content", "Compat", "Compat14")
COMMENT = ("//", "///", "/*", "*")

# name -> (regex, note)
PATTERNS = [
    ("foregroundStyle", r"\.foregroundStyle\(", "iOS 15"),
    ("task", r"\.task\s*\{", "iOS 15"),
    ("task(id:)", r"\.task\(id:", "iOS 15"),
    ("searchable", r"\.searchable\(", "iOS 15"),
    ("AttributedString (type)", r"(?<![\w.])AttributedString\b", "iOS 15"),
    ("textSelection", r"\.textSelection\(", "iOS 15"),
    ("buttonStyle(.bordered)", r"\.buttonStyle\(\.bordered", "iOS 15"),
    ("background(_:in:)", r"\.background\([^\n]*?, in: ", "iOS 15"),
    ("tint(", r"\.tint\(", "iOS 15"),
    ("confirmationDialog", r"\.confirmationDialog\(", "iOS 15"),
    ("Date.formatted", r"\.formatted\((date:|\.dateTime)", "iOS 15"),
    ("Font.monospaced()", r"\.monospaced\(\)", "iOS 16"),
    ("safeAreaInset", r"\.safeAreaInset\(", "iOS 15"),
    ("FocusState", r"@FocusState", "iOS 15"),
    ("URLSession.data(for:)", r"(?:URLSession\.shared|streamingSession|geminiStreamingSession|session|Self\.session)\.data\(for:", "iOS 15"),
    ("TimelineView", r"(?<!\w)TimelineView\(", "iOS 15"),
    ("AsyncImage", r"(?<!\w)AsyncImage\(url:", "iOS 15"),
    ("refreshable", r"\.refreshable\b", "iOS 15"),
    ("Task.sleep(for:)", r"Task\.sleep\(for:", "iOS 16"),
    ("Date.now", r"Date\.now\b", "iOS 15"),
    ("swipeActions", r"\.swipeActions\(", "iOS 15"),
    ("Material", r"\.(ultraThin|thin|regular|thick|bar)Material\b", "iOS 15"),
    ("Environment(\\.dismiss)", r"@Environment\(\\\.dismiss\)", "iOS 15"),
    ("alert(title, isPresented:)", r"\.alert\(\s*(?:AppLocalized|\")", "iOS 15"),
    ("scrollContentBackground", r"\.scrollContentBackground\(", "iOS 16"),
    ("String(localized:)", r"(?<![\w.])String\(localized:", "iOS 15"),
    ("fontWeight", r"\.fontWeight\(", "iOS 16"),
    ("symbolRenderingMode", r"\.symbolRenderingMode\(", "iOS 15"),
    ("scrollIndicators", r"\.scrollIndicators\(", "iOS 15"),
    ("overlay(alignment:)", r"\.overlay\(alignment:", "iOS 15"),
    ("animation(_:value:)", r"\.animation\([^\n]*?, value:", "iOS 15"),
    ("listRowSeparator", r"\.listRowSeparator\(", "iOS 15"),
    ("dynamicTypeSize", r"\.dynamicTypeSize\(", "iOS 15"),
    # handed to the sibling iOS 15 compat layer (sub-agent C)
    ("NavigationStack", r"(?<!\w)NavigationStack\s*[\({]", "iOS 16"),
    ("LabeledContent", r"(?<!\w)LabeledContent\b", "iOS 16"),
    ("presentationDetents", r"\.presentationDetents\(", "iOS 16"),
    ("navigationDestination", r"\.navigationDestination\(", "iOS 16"),
    ("shareLink/ShareLink", r"(?<!\w)ShareLink\b", "iOS 16"),
    ("photosPicker", r"\.photosPicker\(", "iOS 16"),
    ("Transferable", r"(?<![\w.])Transferable\b", "iOS 16"),
    ("toolbarBackground", r"\.toolbarBackground\(", "iOS 16"),
    ("toolbar(.hidden)", r"\.toolbar\(\.(?:hidden|visible)", "iOS 16"),
]


def scan(root):
    counts = {name: [0, set()] for name, _, _ in PATTERNS}
    for dp, dn, fn in os.walk(root):
        dn[:] = [d for d in dn if d not in SKIP]
        for f in fn:
            if not f.endswith(".swift"):
                continue
            path = os.path.join(dp, f)
            try:
                text = open(path, encoding="utf-8", errors="replace").read()
            except OSError:
                continue
            for name, pat, _ in PATTERNS:
                hits = 0
                for m in re.finditer(pat, text):
                    ls = text.rfind("\n", 0, m.start()) + 1
                    if text[ls:m.start()].lstrip().startswith(COMMENT):
                        continue
                    hits += 1
                if hits:
                    counts[name][0] += hits
                    counts[name][1].add(path)
    return counts


def main():
    root = sys.argv[1] if len(sys.argv) > 1 else "src/ios"
    counts = scan(root)
    if "--json" in sys.argv:
        print(json.dumps({k: [v[0], len(v[1])] for k, v in counts.items()}, indent=2))
        return
    print(f"{'API':<32}{'ios':<8}{'count':>7}{'files':>7}")
    for name, _, ios in PATTERNS:
        n, files = counts[name]
        print(f"{name:<32}{ios:<8}{n:>7}{len(files):>7}")


if __name__ == "__main__":
    main()
