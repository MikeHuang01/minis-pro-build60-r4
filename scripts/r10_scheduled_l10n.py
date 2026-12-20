# -*- coding: utf-8 -*-
"""Insert R10 scheduled-task management localization keys (idempotent)."""
import json
import os
import re
import sys

sys.stdout.reconfigure(encoding="utf-8")
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CAT = os.path.join(ROOT, "src", "ios", "Localizable.xcstrings")

# key -> (en, zh-Hans, zh-Hant); English value intentionally equals the key.
NEW = {
    "Scheduled Tasks": ("Scheduled Tasks", "定时任务", "定時任務"),
    "All Scheduled Tasks": ("All Scheduled Tasks", "全部定时任务", "所有定時任務"),
    "No scheduled tasks. Ask Minis to schedule one, or use minis-scheduled in the shell.": (
        "No scheduled tasks. Ask Minis to schedule one, or use minis-scheduled in the shell.",
        "暂无定时任务。请让 Minis 安排任务，或在 Shell 中使用 minis-scheduled。",
        "目前沒有定時任務。請讓 Minis 安排任務，或在 Shell 中使用 minis-scheduled。"),
    "Lets the assistant schedule prompts to run later or on a schedule (minis-scheduled). When off, the assistant is not told about it, existing tasks pause (they are kept), and the Scheduled Tasks button on the chat list is hidden.": (
        "Lets the assistant schedule prompts to run later or on a schedule (minis-scheduled). When off, the assistant is not told about it, existing tasks pause (they are kept), and the Scheduled Tasks button on the chat list is hidden.",
        "允许助手安排稍后或定期运行的提示词（minis-scheduled）。关闭后，助手不会获知此功能，现有任务会暂停并保留，聊天列表中的定时任务按钮也会隐藏。",
        "允許助理安排稍後或定期執行的提示詞（minis-scheduled）。關閉後，助理不會得知此功能，現有任務會暫停並保留，聊天列表中的定時任務按鈕也會隱藏。"),
    "Delete this scheduled task?": ("Delete this scheduled task?", "删除此定时任务？", "刪除此定時任務？"),
    "Next: %@": ("Next: %@", "下次运行：%@", "下次執行：%@"),
    "Paused; next run in %@": ("Paused; next run in %@", "已暂停；原定 %@ 后运行", "已暫停；原定 %@ 後執行"),
    "Pause": ("Pause", "暂停", "暫停"),
    "Enable": ("Enable", "启用", "啟用"),
    "Run Now": ("Run Now", "立即运行", "立即執行"),
    "Delete scheduled task": ("Delete scheduled task", "删除定时任务", "刪除定時任務"),
    "Cancel running task": ("Cancel running task", "取消正在运行的任务", "取消正在執行的任務"),
    "Paused: Scheduled Tasks is off": ("Paused: Scheduled Tasks is off", "已暂停：定时任务功能已关闭", "已暫停：定時任務功能已關閉"),
    "Task started.": ("Task started.", "任务已开始。", "任務已開始。"),
    "Task could not be started.": ("Task could not be started.", "无法启动任务。", "無法啟動任務。"),
}

def esc(value):
    return json.dumps(value, ensure_ascii=False)

def entry_text(key, values):
    lines = [f"    {esc(key)} : {{", '      "extractionState" : "manual",', '      "localizations" : {']
    for lang, value in zip(("en", "zh-Hans", "zh-Hant"), values):
        lines += [f"        {esc(lang)} : {{", '          "stringUnit" : {',
                  '            "state" : "translated",', f'            "value" : {esc(value)}',
                  '          }', '        },']
    lines[-1] = "        }"
    lines += ["      }", "    },"]
    return "\n".join(lines)

raw = open(CAT, encoding="utf-8").read()
existing = json.loads(raw)["strings"]
to_add = [(key, values) for key, values in NEW.items() if key not in existing]
if not to_add:
    print("nothing to add")
    raise SystemExit(0)
match = re.search(r'\n  \},\n  "version"', raw)
if not match:
    raise SystemExit("could not locate end of strings object")
head = raw[:match.start()]
if not head.rstrip().endswith(","):
    head = head.rstrip() + ","
new_raw = head + "\n" + "\n".join(entry_text(k, v) for k, v in to_add)[:-1] + raw[match.start():]
checked = json.loads(new_raw)
for key, values in to_add:
    locs = checked["strings"][key]["localizations"]
    for lang, want in zip(("en", "zh-Hans", "zh-Hant"), values):
        unit = locs[lang]["stringUnit"]
        if unit["state"] != "translated" or unit["value"] != want:
            raise SystemExit(f"{key[:60]} {lang} did not land verbatim")
open(CAT, "w", encoding="utf-8", newline="\n").write(new_raw)
print(f"INSERTED {len(to_add)} scheduled-task localization keys")
