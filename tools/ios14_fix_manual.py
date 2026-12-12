#!/usr/bin/env python3
"""Manual fix-ups for the foregroundStyle stragglers (batch 3).

Each entry is an exact old -> new text pair; the script asserts the old text is
present exactly once, so a future refactor breaks loudly instead of silently.
"""
import sys

ROOT = "src/ios/"

FIXES = [
    # 1. AnyShapeStyle ternary -> plain Color ternary
    ("Views/Providers/ProviderInstancesView.swift",
     ".foregroundStyle(credentialDisplay.needsReauth ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))",
     ".foregroundColor(credentialDisplay.needsReauth ? Color.red : .secondary)"),

    # 2. two-tone palette symbol: iOS 14 has no multi-style foreground, keep the
    #    glyph colour and drop the palette second tone (the chip background is
    #    already behind it).
    ("Views/Chat/ChatInputBar.swift",
     ".foregroundStyle(chipFg, chipBg)",
     ".foregroundColor(chipFg)"),

    # 3. AnyShapeStyle(.tertiary) ternary -> Color(UIColor.tertiaryLabel)
    ("Views/Settings/BackupRestoreView.swift",
     """.foregroundStyle(path.isEmpty || loading ? AnyShapeStyle(.tertiary)
                                                         : AnyShapeStyle(.tint))""",
     """.foregroundColor(path.isEmpty || loading ? Color(UIColor.tertiaryLabel)
                                                   : .accentColor)"""),

    # 4. same shape, different file
    ("Views/Settings/RcloneAddServerView.swift",
     """.foregroundStyle(isConnecting ? AnyShapeStyle(.secondary)
                                                      : AnyShapeStyle(.tint))""",
     """.foregroundColor(isConnecting ? Color.secondary
                                              : .accentColor)"""),

    # 5. LinearGradient on a symbol: iOS 14 cannot paint a gradient as a
    #    foreground style, so paint the gradient as an overlay and mask it with
    #    the same glyph. Visual result is identical to the iOS 15 original.
    ("Views/Chat/ChatMessageViews.swift",
     """                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color(red: 0.72, green: 0.69, blue: 0.59),
                                     Color(red: 0.6, green: 0.6, blue: 0.55)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )""",
     """                    .foregroundColor(Color(red: 0.72, green: 0.69, blue: 0.59))
                    .overlay(
                        LinearGradient(
                            colors: [Color(red: 0.72, green: 0.69, blue: 0.59),
                                     Color(red: 0.6, green: 0.6, blue: 0.55)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .mask(
                            Image(systemName: "sparkles")
                                .font(.system(size: 18, weight: .semibold))
                        )
                    )"""),
]

fail = 0
for rel, old, new in FIXES:
    path = ROOT + rel
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    n = text.count(old)
    if n != 1:
        print(f"SKIP {rel}: expected 1 occurrence, found {n}")
        fail += 1
        continue
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(text.replace(old, new))
    print(f"OK   {rel}")

sys.exit(1 if fail else 0)
