# -*- coding: utf-8 -*-
"""Insert the R10 model-optimization localization keys (idempotent)."""
import json
import os
import re
import sys

sys.stdout.reconfigure(encoding="utf-8")

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CAT = os.path.join(ROOT, "src", "ios", "Localizable.xcstrings")

NEW = {
    "Add Existing Model": (
        "Add Existing Model",
        "添加已有模型",
        "新增已有模型",
    ),
    "No models shown. Add an existing model below.": (
        "No models shown. Add an existing model below.",
        "当前没有显示的模型。请在下方添加已有模型。",
        "目前沒有顯示的模型。請在下方新增已有模型。",
    ),
    "All configured DeepSeek and Claude models are already shown.": (
        "All configured DeepSeek and Claude models are already shown.",
        "已配置的 DeepSeek 和 Claude 模型都已显示。",
        "已設定的 DeepSeek 和 Claude 模型都已顯示。",
    ),
    "Restored models follow the global default until you choose a per-model mode.": (
        "Restored models follow the global default until you choose a per-model mode.",
        "重新添加的模型在选择单独模式前跟随全局默认。",
        "重新新增的模型在選擇單獨模式前跟隨全域預設。",
    ),
    # [T-r10-aojit-tools] No-built-in-image AOJIT screen: explanation + a plain
    # tools checklist. These do NOT enable AOJIT and never claim a build-id match.
    "AOJIT runs translations recorded ahead of time and compiled into the app. It is not a download source, and installing tools below does not turn it on.": (
        "AOJIT runs translations recorded ahead of time and compiled into the app. It is not a download source, and installing tools below does not turn it on.",
        "AOJIT 运行的是提前录制并编译进 App 的翻译代码。它不是可下载的软件源，安装下面的工具也不会启用 AOJIT。",
        "AOJIT 執行的是提前錄製並編譯進 App 的翻譯程式碼。它不是可下載的軟體來源，安裝下面的工具也不會啟用 AOJIT。",
    ),
    "Installed version: %@": (
        "Installed version: %@",
        "已安装版本：%@",
        "已安裝版本：%@",
    ),
    "Installed %@. AOJIT stays off: this build does not include its image.": (
        "Installed %@. AOJIT stays off: this build does not include its image.",
        "已安装 %@。AOJIT 仍保持关闭：此构建不包含它的镜像。",
        "已安裝 %@。AOJIT 仍保持關閉：此建置不包含它的鏡像。",
    ),
    "Installing %@ failed. Nothing else was changed.\n%@": (
        "Installing %@ failed. Nothing else was changed.\n%@",
        "安装 %@ 失败，其他内容未改动。\n%@",
        "安裝 %@ 失敗，其他內容未變更。\n%@",
    ),
    "Retry this step": (
        "Retry this step",
        "重试此步骤",
        "重試此步驟",
    ),
    "Retry this step?": (
        "Retry this step?",
        "重试这个步骤？",
        "重試這個步驟？",
    ),
    "Ask the assistant to retry only this failed step using the failure reason. All earlier steps and history stay intact.": (
        "Ask the assistant to retry only this failed step using the failure reason. All earlier steps and history stay intact.",
        "让助手参考失败原因只重试这个失败步骤。之前的步骤与历史都会保留。",
        "讓助手參考失敗原因只重試這個失敗步驟。之前的步驟與歷史都會保留。",
    ),
    "Retry this failed step: %@\n\nFailure: %@\n\nPlease retry only this step, using the failure to improve the approach. Keep all earlier steps and history; do not restart the task.": (
        "Retry this failed step: %@\n\nFailure: %@\n\nPlease retry only this step, using the failure to improve the approach. Keep all earlier steps and history; do not restart the task.",
        "重试这个失败的步骤：%@\n\n失败原因：%@\n\n请只重试这一步，参考失败原因改进做法；保留之前的所有步骤和历史，不要重做整个任务。",
        "重試這個失敗的步驟：%@\n\n失敗原因：%@\n\n請只重試這一步，參考失敗原因改進做法；保留之前的所有步驟和歷史，不要重做整個任務。",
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
