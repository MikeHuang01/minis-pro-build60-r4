#!/usr/bin/env python3
"""iOS 16 API -> Compat/ shim migration for the iOS 14 port of the 1.15 tree.

    python3 tools/ios16_migrate.py --step <name> [--apply]

Steps (all idempotent, all skip comment-only lines):
  navstack   NavigationStack            -> CompatNavigationStack   (path: form left alone)
  labeled    LabeledContent             -> CompatLabeledContent
  detents    .presentationDetents(      -> .compatDetents(
  navdest    .navigationDestination(    -> .compatNavigationDestination(
  share      ShareLink(                 -> CompatShareLink(
  photos     .photosPicker(             -> .compatPhotoPicker(
  toolbar    .toolbarBackground(        -> .compatToolbarBackground(
  placements .topBarTrailing/.topBarLeading -> .compatTopBar*/Leading
  shapes     AnyShape / UnevenRoundedRectangle -> AnyShapeCompat / UnevenRoundedShape
  geometry   .onGeometryChange(         -> .compatOnGeometryChange(
  flowlayout FlowLayout(                -> CompatFlowLayout(
  photosui   .photosPicker / PhotosPickerItem -> compat forms
"""
import argparse, os, re, sys

ROOT = "src/ios"
SKIP_DIRS = ("MinisTests", "MinisUITests", "MinisTestHost", "Vendor", "Preview Content",
             "Compat14", "Compat", ".git")
COMMENT = ("//", "///", "/*", "*")


def iter_swift(root):
    for dp, dn, fn in os.walk(root):
        dn[:] = [d for d in dn if d not in SKIP_DIRS]
        for f in sorted(fn):
            if f.endswith(".swift"):
                yield os.path.join(dp, f)


def sub_lines(text, pattern, repl, guard=None):
    n = 0
    out = []
    for line in text.split("\n"):
        if line.lstrip().startswith(COMMENT):
            out.append(line)
            continue
        if guard and guard in line:
            out.append(line)
            continue
        new, k = re.subn(pattern, repl, line)
        n += k
        out.append(new)
    return "\n".join(out), n


def run(step, text):
    if step == "navstack":
        # `NavigationStack(path:)` keeps the real type (handled per file with an
        # availability split); everything else becomes the shim.
        return sub_lines(text, r"(?<![\w.])NavigationStack\s*\{", "CompatNavigationStack {",
                         guard="NavigationStack(path:")
    if step == "labeled":
        return sub_lines(text, r"(?<![\w.])LabeledContent\b", "CompatLabeledContent")
    if step == "detents":
        return sub_lines(text, r"\.presentationDetents\(", ".compatDetents(")
    if step == "navdest":
        return sub_lines(text, r"\.navigationDestination\(", ".compatNavigationDestination(")
    if step == "share":
        return sub_lines(text, r"(?<![\w.])ShareLink\(", "CompatShareLink(")
    if step == "photos":
        return sub_lines(text, r"\.photosPicker\(", ".compatPhotoPicker(")
    if step == "toolbar":
        return sub_lines(text, r"\.toolbarBackground\(", ".compatToolbarBackground(")
    if step == "placements":
        text, a = sub_lines(text, r"\.topBarTrailing\b", ".compatTopBarTrailing")
        text, b = sub_lines(text, r"\.topBarLeading\b", ".compatTopBarLeading")
        return text, a + b
    if step == "shapes":
        text, a = sub_lines(text, r"(?<![\w.])(?<!Any)AnyShape(?!Style)(?![\w])", "AnyShapeCompat")
        text, b = sub_lines(text, r"(?<![\w.])UnevenRoundedRectangle\(", "UnevenRoundedShape(")
        return text, a + b
    if step == "geometry":
        return sub_lines(text, r"\.onGeometryChange\(", ".compatOnGeometryChange(")
    if step == "flowlayout":
        return sub_lines(text, r"(?<![\w.])FlowLayout\(", "CompatFlowLayout(")
    raise SystemExit("unknown step " + step)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--step", required=True)
    ap.add_argument("--apply", action="store_true")
    a = ap.parse_args()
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
    for p, n in total[:20]:
        print(f"  {p} — {n}")


if __name__ == "__main__":
    main()
