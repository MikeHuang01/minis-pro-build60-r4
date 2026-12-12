#!/usr/bin/env python3
"""Extract user-visible string literals from SwiftUI call sites and report
which ones lack a zh-Hans translation in Localizable.xcstrings."""
import json, re, sys, os, collections

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__))) + "/src/ios"
CAT = ROOT + "/Localizable.xcstrings"

# Call sites whose first string literal is a LocalizedStringKey.
PATTERNS = [
    r'\bText\("((?:[^"\\]|\\.)*)"',
    r'\bSection\("((?:[^"\\]|\\.)*)"',
    r'\bnavigationTitle\("((?:[^"\\]|\\.)*)"',
    r'\bButton\("((?:[^"\\]|\\.)*)"',
    r'\bLabel\("((?:[^"\\]|\\.)*)"\s*,',
    r'\bToggle\("((?:[^"\\]|\\.)*)"\s*,',
    r'\bPicker\("((?:[^"\\]|\\.)*)"\s*,',
    r'\b\.alert\("((?:[^"\\]|\\.)*)"',
    r'\b\.confirmationDialog\("((?:[^"\\]|\\.)*)"',
    r'\bTextField\("((?:[^"\\]|\\.)*)"',
    r'\bStepper\("((?:[^"\\]|\\.)*)"',
    r'\bSecureField\("((?:[^"\\]|\\.)*)"',
    r'\bLink\("((?:[^"\\]|\\.)*)"',
    r'\bSection\s*\(\s*header:\s*Text\("((?:[^"\\]|\\.)*)"',
]

def sweep(files):
    out = collections.defaultdict(list)  # key -> [(file, line)]
    pats = [re.compile(p) for p in PATTERNS]
    for f in files:
        try:
            lines = open(f, encoding='utf-8').read().splitlines()
        except Exception:
            continue
        for i, line in enumerate(lines, 1):
            if line.lstrip().startswith('//'):
                continue
            for p in pats:
                for m in p.finditer(line):
                    k = m.group(1)
                    if not k.strip():
                        continue
                    if '\\(' in k:      # interpolation: not a static key
                        continue
                    out[k].append((f, i))
    return out

if __name__ == '__main__':
    targets = sys.argv[1:] or [ROOT + "/Views", ROOT + "/Providers", ROOT + "/Agent"]
    files = []
    for t in targets:
        if os.path.isfile(t):
            files.append(t)
        else:
            for dp, _, fn in os.walk(t):
                files += [os.path.join(dp, x) for x in fn if x.endswith('.swift')]
    keys = sweep(files)
    cat = json.load(open(CAT))
    strings = cat['strings']
    missing, nozh, ok = [], [], 0
    for k, locs in sorted(keys.items()):
        e = strings.get(k)
        if e is None:
            missing.append((k, locs))
        else:
            loc = (e.get('localizations') or {})
            zh = loc.get('zh-Hans') or {}
            val = (zh.get('stringUnit') or {}).get('value')
            if not val:
                nozh.append((k, locs))
            else:
                ok += 1
    print(f"files={len(files)} distinct keys={len(keys)} ok={ok} missing_entry={len(missing)} no_zh={len(nozh)}")
    print("\n=== MISSING ENTRY (no catalog key) ===")
    for k, locs in missing:
        print(f"{k!r}  <- {locs[0][0].replace(ROOT+'/','')}:{locs[0][1]}  ({len(locs)})")
    print("\n=== PRESENT BUT NO ZH-HANS ===")
    for k, locs in nozh:
        print(f"{k!r}  <- {locs[0][0].replace(ROOT+'/','')}:{locs[0][1]}  ({len(locs)})")
