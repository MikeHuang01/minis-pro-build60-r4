# -*- coding: utf-8 -*-
"""Insert the R14 localization keys (idempotent).

Keys come from scripts/r14_l10n_data.json: en / zh-Hans / zh-Hant for the
Web Search hardening UI text. The English value always equals the key.
Same algorithm as scripts/r12_add_l10n.py, pointed at the R14 data file.
"""
import json
import os
import re
import sys

sys.stdout.reconfigure(encoding="utf-8")

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CAT = os.path.join(ROOT, "src", "ios", "Localizable.xcstrings")
DATA = os.path.join(ROOT, "scripts", "r14_l10n_data.json")
NEW = json.load(open(DATA, encoding="utf-8"))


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
