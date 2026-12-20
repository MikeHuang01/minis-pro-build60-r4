# -*- coding: utf-8 -*-
"""Insert the R9 About-page localization keys without rewriting the catalog.

The catalog is a huge hand-formatted JSON file; json.dump would reorder and
reindent all of it. Append literal entries at the end of the "strings" object
instead, then re-parse the whole file to prove it is still valid and every
value landed verbatim.
"""
import json
import os
import re
import sys

sys.stdout.reconfigure(encoding="utf-8")

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CAT = os.path.join(ROOT, "src", "ios", "Localizable.xcstrings")

# key -> (en, zh-Hans, zh-Hant). The English value must equal the key.
NEW = {
    "Channel: %@": (
        "Channel: %@",
        "渠道：%@",
        "頻道：%@",
    ),
    # Official Minis About copy (the screenshot's exact Simplified Chinese).
    "Minis is your fully local, fully private on-device Agent.": (
        "Minis is your fully local, fully private on-device Agent.",
        "Minis 是您完全本地、完全私密的设备端 Agent。",
        "Minis 是您完全本機、完全私密的裝置端 Agent。",
    ),
    "App Store": ("App Store", "App Store", "App Store"),
    "TrollStore": ("TrollStore", "TrollStore", "TrollStore"),
    "SideLoad": ("SideLoad", "侧载", "側載"),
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
            f"            \"value\" : {esc(value)}",
            "          }",
            "        },",
        ]
    lines[-1] = "        }"
    lines += ["      }", "    },"]
    return "\n".join(lines)


raw = open(CAT, encoding="utf-8").read()
existing = json.loads(raw)["strings"]
to_add = [(key, values) for key, values in NEW.items() if key not in existing]
for key in NEW:
    if key in existing:
        print(f"SKIP (already present): {key[:80]}…")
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
