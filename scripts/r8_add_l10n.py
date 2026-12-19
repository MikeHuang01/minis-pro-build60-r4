# -*- coding: utf-8 -*-
"""Insert the four R8 localization keys without rewriting the catalog.

The catalog is a huge hand-formatted JSON file; json.dump would reorder and
reindent all of it. Append literal entries at the end of the "strings" object
instead, then re-parse the whole file to prove it is still valid and every
value landed verbatim.
"""
import json
import re
import sys

sys.stdout.reconfigure(encoding="utf-8")

CAT = r"D:\文档\deepseek-harness\Minis\work\r4\src\ios\Localizable.xcstrings"

# key -> (en, zh-Hans, zh-Hant). The English value must equal the key.
NEW = {
    "First Token": (
        "First Token",
        "首Token",
        "首個 Token",
    ),
    "First token %@": (
        "First token %@",
        "首Token %@",
        "首個 Token %@",
    ),
    "Applied when Minis next launches: the region is allocated once and does not grow.": (
        "Applied when Minis next launches: the region is allocated once and does not grow.",
        "在 Minis 下次启动时生效：代码区只分配一次，不会增长。",
        "在 Minis 下次啟動時生效：程式碼區只配置一次，不會增長。",
    ),
    "Runs the ARM64 translator instead of the gadget dispatcher. The code region uses the size set above and is fixed when Minis launches, so restart after changing it. Below iOS 26 a TrollStore or jailbroken device takes the self-mapped route; on iOS 26/27 only an attached debugger (StikDebug) or a platform binary can grant executable memory.": (
        "Runs the ARM64 translator instead of the gadget dispatcher. The code region uses the size set above and is fixed when Minis launches, so restart after changing it. Below iOS 26 a TrollStore or jailbroken device takes the self-mapped route; on iOS 26/27 only an attached debugger (StikDebug) or a platform binary can grant executable memory.",
        "运行 ARM64 翻译器而非 gadget 调度器。代码区使用上方设定的大小，并在 Minis 启动时固定，因此修改后需重启。在 iOS 26 以下，TrollStore 或越狱设备自行映射代码区；在 iOS 26/27 上，只有已附加的调试器（StikDebug）或平台二进制才能授予可执行内存。",
        "執行 ARM64 轉譯器而非 gadget 排程器。程式碼區使用上方設定的大小，並在 Minis 啟動時固定，因此修改後需重新啟動。在 iOS 26 以下，TrollStore 或越獄裝置自行對映程式碼區；在 iOS 26/27 上，只有已附加的偵錯器（StikDebug）或平台二進位才能授予可執行程式記憶體。",
    ),
    # [T-aojit-no-images] This build ships no AOT images; never imply acceleration.
    "This build has no AOJIT images; installing packages will not enable AOJIT acceleration.": (
        "This build has no AOJIT images; installing packages will not enable AOJIT acceleration.",
        "此构建未内置 AOJIT 镜像；安装软件包不会启用 AOJIT 加速。",
        "此版本未內建 AOJIT 映像；安裝套件不會啟用 AOJIT 加速。",
    ),
    "No AOJIT images in this build": (
        "No AOJIT images in this build",
        "此构建没有 AOJIT 镜像",
        "此版本沒有 AOJIT 映像",
    ),
    "Checking AOJIT image availability…": (
        "Checking AOJIT image availability…",
        "正在检查 AOJIT 镜像…",
        "正在檢查 AOJIT 映像…",
    ),
    "AOJIT image availability could not be read.": (
        "AOJIT image availability could not be read.",
        "无法读取 AOJIT 镜像状态。",
        "無法讀取 AOJIT 映像狀態。",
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
