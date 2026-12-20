# -*- coding: utf-8 -*-
"""Insert the R11 localization keys (idempotent).

Run from the repository root:
    python3 scripts/r11_add_l10n.py
"""
import json
import os
import re
import sys

sys.stdout.reconfigure(encoding="utf-8")

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CAT = os.path.join(ROOT, "src", "ios", "Localizable.xcstrings")

NEW = {
    # Composer telemetry VoiceOver: number of successful compactions in this
    # session (the visible number sits inside the context ring).
    "compacted %d times": (
        "compacted %d times",
        "已压缩 %d 次",
        "已壓縮 %d 次",
    ),
    # AOJIT screen: modules without a built-in image are listed separately and
    # never show Ready/Partial/coverage/Fix/Restore.
    "Not built into this build": (
        "Not built into this build",
        "此构建未内置",
        "此建置未內建",
    ),
    "These modules have no image in this build. They keep using runtime JIT; installing them does not enable AOJIT for them.": (
        "These modules have no image in this build. They keep using runtime JIT; installing them does not enable AOJIT for them.",
        "这些模块在此构建中没有镜像，仍使用运行时 JIT；安装它们不会为这些模块启用 AOJIT。",
        "這些模組在此建置中沒有鏡像，仍使用執行階段 JIT；安裝它們不會為這些模組啟用 AOJIT。",
    ),
}


def esc(value: str) -> str:
    return json.dumps(value, ensure_ascii=False)


def entry_text(key: str, values) -> str:
    en, hans, hant = values
    lines = [f"    {esc(key)} : {{", '      "extractionState" : "manual",', '      "localizations" : {']
    for lang, value in (("en", en), ("zh-Hans", hans), ("zh-Hant", hant)):
        lines += [
            f"        {esc(lang)} : {{",
            '          "stringUnit" : {',
            '            "state" : "translated",',
            f'            "value" : {esc(value)}',
            "          }",
            "        },",
        ]
    lines[-1] = "        }"
    lines += ["      }", "    },"]
    return "\n".join(lines)


raw = open(CAT, encoding="utf-8").read()
existing = json.loads(raw)["strings"]
to_add = [(key, values) for key, values in NEW.items() if key not in existing]
if not to_add:
    print("nothing to add")
    sys.exit(0)

match = re.search(r'\n  \},\n  "version"', raw)
if not match:
    raise SystemExit("could not locate the end of the strings object")

block = "\n".join(entry_text(key, values) for key, values in to_add)
head = raw[:match.start()]
if not head.rstrip().endswith(","):
    head = head.rstrip() + ","
new_raw = head + "\n" + block[:-1] + raw[match.start():]

checked = json.loads(new_raw)
for key, values in to_add:
    locs = checked["strings"][key]["localizations"]
    for lang, want in zip(("en", "zh-Hans", "zh-Hant"), values):
        unit = locs[lang]["stringUnit"]
        if unit["state"] != "translated" or unit["value"] != want:
            raise SystemExit(f"{key[:50]} {lang} did not land verbatim")
    if locs["en"]["stringUnit"]["value"] != key:
        raise SystemExit(f"{key[:50]} en value must equal the key")

open(CAT, "w", encoding="utf-8", newline="\n").write(new_raw)
print(f"INSERTED {len(to_add)} key(s); catalog now {len(checked['strings'])} keys")
for key, _ in to_add:
    print("  +", key[:110])
