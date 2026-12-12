#!/usr/bin/env python3
"""Extra iOS 14 migrations that the main driver does not cover.

    python3 tools/ios14_extra_migrate.py --step <name> [--apply]

Steps: onSubmit, submitLabel, autocap, dismissDisabled, contentTransition,
scrollIndicators, symbolRenderingMode, fontWeight.
Idempotent: running a step twice changes nothing.
"""
import argparse, os, re, sys

ROOT = "src/ios"
SKIP_DIRS = ("MinisTests", "MinisUITests", "MinisTestHost", "Vendor", "Preview Content",
             "Compat14", "Compat", ".git")
COMMENT = ("//", "///", "/*", "*")

# fontWeight: iOS 16 `View.fontWeight`. Text.bold() exists on iOS 13, so a Text
# receiver is upgraded to .bold(); every other receiver (Image, Button) loses the
# weight entirely. Curated per file:value because the receiver is only knowable
# from the surrounding chain.
FONT_WEIGHT_DELETE = [
    ("src/ios/Views/Settings/AppearanceSettingsView.swift", ".fontWeight(.semibold)"),
    ("src/ios/Views/Settings/BackupSettingsView.swift", ".fontWeight(.medium)"),
    ("src/ios/Views/ContentView/Sidebar/FolderPickerSheet.swift", ".fontWeight(.semibold)"),
    ("src/ios/Views/Chat/AssistantBlockView.swift", ".fontWeight(.semibold)"),
    ("src/ios/Views/Chat/AIChatView/Sheets/SpeechLanguagePickerSheet.swift", ".fontWeight(.semibold)"),
    ("src/ios/Views/Settings/StorageManagementView.swift", None),  # see below
]
FONT_WEIGHT_BOLD = [
    ("src/ios/WebApp/WebAppAddToHomeSheet.swift", ".fontWeight(.semibold)"),
    ("src/ios/Views/Rootfs/RootfsResetButton.swift", ".fontWeight(.bold)"),
    ("src/ios/Shared/Config/Confirm/ConfigConfirmSheet.swift", ".fontWeight(.medium)"),
    ("src/ios/Views/Settings/BackupRestoreView.swift", ".fontWeight(.semibold)"),
    ("src/ios/Views/Settings/StorageManagementView.swift", ".fontWeight(.semibold)"),
    ("src/ios/Views/Settings/EnvironmentVariablesView.swift", ".fontWeight(.medium)"),
]

SIMPLE = {
    "onSubmit": (".onSubmit", ".compat14OnSubmit"),
    "submitLabel": (".submitLabel(", ".compat14SubmitLabel("),
    "autocap": (".textInputAutocapitalization(", ".compat14TextInputAutocapitalization("),
    "dismissDisabled": (".interactiveDismissDisabled(", ".compat14InteractiveDismissDisabled("),
    "contentTransition": (".contentTransition(", ".compat14ContentTransition("),
    "scrollIndicators": (".scrollIndicators(", ".compatScrollIndicators("),
}


def iter_swift(root):
    for dp, dn, fn in os.walk(root):
        dn[:] = [d for d in dn if d not in SKIP_DIRS]
        for f in sorted(fn):
            if f.endswith(".swift"):
                yield os.path.join(dp, f)


def is_comment(line):
    return line.lstrip().startswith(COMMENT)


def run(step, text):
    if step in SIMPLE:
        old, new = SIMPLE[step]
        n = 0
        out = []
        for line in text.split("\n"):
            if not is_comment(line) and old in line and new not in line:
                line = line.replace(old, new)
                n += 1
            out.append(line)
        return "\n".join(out), n
    if step == "symbolRenderingMode":
        # only one real call site: `.symbolRenderingMode(.hierarchical)` on an
        # Image. iOS 14 has no rendering-mode control; dropping it keeps the
        # monochrome glyph (the same result .hierarchical gives for a single
        # colour hierarchy on 15).
        n = 0
        out = []
        for line in text.split("\n"):
            if not is_comment(line) and ".symbolRenderingMode(" in line:
                n += 1
                continue
            out.append(line)
        return "\n".join(out), n
    raise SystemExit("unknown step " + step)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--step", required=True)
    ap.add_argument("--apply", action="store_true")
    a = ap.parse_args()

    if a.step == "fontWeight":
        n = 0
        for path, token in FONT_WEIGHT_DELETE:
            if token is None:
                continue
            s = open(path).read()
            lines = [l for l in s.split("\n") if not (not is_comment(l) and token in l)]
            if len(lines) != len(s.split("\n")):
                n += 1
                if a.apply:
                    open(path, "w").write("\n".join(lines))
                print("  DROP", path, token)
        for path, token in FONT_WEIGHT_BOLD:
            s = open(path).read()
            if token not in s:
                continue
            s = s.replace(token, ".bold()")
            n += 1
            if a.apply:
                open(path, "w").write(s)
            print("  BOLD", path, token)
        print(f"[fontWeight] {n} call site(s) rewritten" + ("" if a.apply else " (dry run)"))
        return

    total = []
    for path in iter_swift(ROOT):
        text = open(path, encoding="utf-8").read()
        new, n = run(a.step, text)
        if n:
            total.append((path, n))
            if a.apply:
                open(path, "w", encoding="utf-8").write(new)
    print(f"[{a.step}] {len(total)} file(s), {sum(n for _, n in total)} site(s)"
          + ("" if a.apply else " (dry run)"))
    for p, n in total:
        print(f"  {p} — {n}")


if __name__ == "__main__":
    main()
