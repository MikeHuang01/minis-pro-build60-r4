#!/usr/bin/env python3
"""Rewrite SwiftUI localized-string call sites so they go through
`AppLocalized(...)`, which resolves against the in-app language bundle.

SwiftUI's own `Text("key")` / `Section("key")` / `navigationTitle("key")` path
looks strings up with `String(localized:)`, which bypasses the ObjC
`Bundle.localizedString` swizzle the in-app language picker installs. Result:
section headers and titles stayed English after switching to Chinese. Routing
the literal through `AppLocalized` fixes that.

The rewrite is textual but state-aware: comments and string literals are
scanned so nothing inside a comment or a nested string is touched, and
interpolated literals (`"\(x)"`) are left alone (String.LocalizationValue
interpolation typing is not guaranteed for arbitrary expressions).

Usage:  localize_swift.py [--apply] <path> [<path> ...]
"""
import os
import re
import sys

# name -> True when the converted form must be followed by a comma (the call
# takes further arguments, so a bare string is not a valid overload).
CALLS = {
    "Text": False,
    "Section": False,
    "Button": False,
    "Label": False,
    "Toggle": True,
    "Picker": True,
    "TextField": True,
    "SecureField": True,
    "Stepper": True,
    "Link": True,
    "Menu": True,
    "NavigationLink": True,
    ".alert": False,
    ".confirmationDialog": False,
    ".navigationTitle": False,
    ".navigationBarTitle": False,
}

IDENT = re.compile(r"[A-Za-z0-9_]")


def scan(text):
    """Yield (index, name, quote_index, end_index_after_close_quote)."""
    i, n = 0, len(text)
    out = []
    # skip set: ranges already consumed as string literals of converted calls
    while i < n:
        c = text[i]
        if c == "/" and i + 1 < n and text[i + 1] == "/":
            j = text.find("\n", i)
            i = n if j < 0 else j
            continue
        if c == "/" and i + 1 < n and text[i + 1] == "*":
            j = text.find("*/", i + 2)
            i = n if j < 0 else j + 2
            continue
        if c == '"':
            # a string literal on its own (not a call we handle); skip it whole
            i = skip_string(text, i)
            continue
        if c == "#":
            # #"..."# raw strings, or #if / #selector — only treat #" as string
            m = re.match(r'#+"', text[i:])
            if m:
                i = skip_string(text, i + len(m.group(0)) - 1)
                continue
            i += 1
            continue
        matched = None
        for name in CALLS:
            if not text.startswith(name, i):
                continue
            prev = text[i - 1] if i else ""
            if IDENT.match(prev or " "):
                continue           # part of a longer identifier
            k = i + len(name)
            if name.startswith("."):
                if prev != "." and prev:
                    pass
            # allow whitespace between name and '('
            while k < n and text[k] in " \t":
                k += 1
            if k < n and text[k] == "(":
                k += 1
                while k < n and text[k] in " \t\n":
                    k += 1
                if k < n and text[k] == '"' and not text.startswith('"""', k):
                    matched = (name, k)
                    break
        if matched:
            name, q = matched
            end = skip_string(text, q)
            if end >= n:
                i += 1
                continue
            lit = text[q:end]
            if "\\(" in lit:
                i = end
                continue
            j = end
            while j < n and text[j] in " \t":
                j += 1
            if CALLS[name] and (j >= n or text[j] != ","):
                i = end
                continue
            out.append((i, name, q, end))
            i = end
            continue
        i += 1
    return out


def skip_string(text, start):
    """start points at the opening quote; return index just past the closing one."""
    n = len(text)
    i = start
    if text.startswith('"""', i):
        i += 3
        while i < n:
            if text.startswith('"""', i) and (i == 0 or text[i - 1] != "\\"):
                return i + 3
            i += 1
        return n
    i += 1
    depth = 0
    while i < n:
        c = text[i]
        if c == "\\":
            if i + 1 < n and text[i + 1] == "(":
                depth += 1
                i += 2
                continue
            i += 2
            continue
        if c == ")" and depth:
            depth -= 1
            i += 1
            continue
        if c == '"' and depth == 0:
            return i + 1
        i += 1
    return n


def transform(path, apply=False):
    src = open(path, encoding="utf-8").read()
    edits = scan(src)
    if not edits:
        return 0
    out = src
    for _, name, q, end in reversed(edits):
        out = out[:q] + "AppLocalized(" + out[q:end] + ")" + out[end:]
    if apply:
        open(path, "w", encoding="utf-8").write(out)
    return len(edits)


if __name__ == "__main__":
    args = sys.argv[1:]
    apply = "--apply" in args
    args = [a for a in args if a != "--apply"]
    files = []
    for p in args:
        if os.path.isdir(p):
            for dp, _, fn in os.walk(p):
                files += [os.path.join(dp, f) for f in fn if f.endswith(".swift")]
        else:
            files.append(p)
    total_files = total = 0
    for f in files:
        c = transform(f, apply=apply)
        if c:
            total_files += 1
            total += c
            if not apply:
                print(f"{c:4d}  {f}")
    print(f"{'APPLIED' if apply else 'DRY-RUN'}: {total} call sites in {total_files} files")
