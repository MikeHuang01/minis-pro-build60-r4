#!/usr/bin/env python3
"""Add zh-Hans (and en) entries to Localizable.xcstrings for every user-facing
key the Swift sources use, so switching to Chinese never falls back to English.

Keys are extracted from the call sites, then unescaped (`\\n` -> newline,
`\\"` -> quote) because that is what the runtime looks up.
"""
import json
import os
import re
import sys

ROOT = "/var/minis/workspace/OpenMinis/OpenMinisApp/src/ios"
CAT = ROOT + "/Localizable.xcstrings"

PATTERNS = [
    r'AppLocalized\("((?:[^"\\]|\\.)*)"',
    r'\bText\("((?:[^"\\]|\\.)*)"',
    r'\bSection\("((?:[^"\\]|\\.)*)"',
    r'\bnavigationTitle\("((?:[^"\\]|\\.)*)"',
    r'\bButton\("((?:[^"\\]|\\.)*)"',
    r'\bLabel\("((?:[^"\\]|\\.)*)"\s*,',
    r'\bToggle\("((?:[^"\\]|\\.)*)"\s*,',
    r'\bPicker\("((?:[^"\\]|\\.)*)"\s*,',
    r'\.alert\("((?:[^"\\]|\\.)*)"',
    r'\.confirmationDialog\("((?:[^"\\]|\\.)*)"',
    r'(?:IntentDescription|LocalizedStringResource\s*=|requestValueDialog:|Summary):?\s*"((?:[^"\\]|\\.)*)"',
]

# Hand-written zh-Hans for the keys that are not in the catalog yet.
ZH = {
    "Model Optimization": "模型优化",
    "Optimization Logic": "优化逻辑",
    "App Default": "App 默认",
    "Optimization Logic / App Default per model": "逐模型选择「优化逻辑 / App 默认」",
    "DeepSeek and Claude models can each be switched between Optimization Logic and the App Default request path.":
        "DeepSeek 与 Claude 模型可以分别切换到「优化逻辑」或「App 默认」请求路径。",
    "Optimization Logic keeps the prompt prefix byte-stable and extends the tools cache TTL to 1 hour. App Default sends the request the way the app has always sent it. A per-model choice wins over the global mode above.":
        "「优化逻辑」保持提示前缀字节稳定，并把工具缓存 TTL 延长到 1 小时；「App 默认」按应用一贯的方式发送请求。逐模型的选择优先于上方的全局模式。",
    "No DeepSeek or Claude model yet. Add one under LLM Providers first.":
        "还没有 DeepSeek 或 Claude 模型，请先在「LLM 服务商」中添加。",

    "System Version": "系统版本",
    "Current Device": "当前设备",
    "Tap to open the download page": "点按打开下载页",
    "Install StikDebug (a separate app)": "安装 StikDebug（独立应用）",
    "Enable with TrollStore (alternative)": "使用 TrollStore 启用（备选）",
    "Opening the StikDebug download page. Install it, then come back and tap “Check Again”.":
        "正在打开 StikDebug 下载页，安装后回来点「重新检测」。",
    "StikDebug is not installed. The download page just opened — install it, then come back and tap “Check Again”.":
        "未检测到 StikDebug，已打开下载页 — 安装后回来点「重新检测」。",
    "iOS 26 and later only grant executable memory to an attached debugger (StikDebug) or to a platform binary installed by TrollStore or a jailbreak. On this device, choosing JIT therefore requires the StikDebug attach below.":
        "iOS 26 及以上只向已附加的调试器（StikDebug）或由 TrollStore／越狱安装的平台二进制授予可执行内存。因此本机选择 JIT 必须走下方的 StikDebug 附加。",
    "Below iOS 26, TrollStore or a jailbreak can grant executable memory on its own — no debugger is needed. StikDebug also works if you prefer it.":
        "iOS 26 以下，TrollStore 或越狱可以自行授予可执行内存，无需调试器；如果你更习惯用 StikDebug 也可以。",
    "JIT": "JIT",
    "Keeps the prompt prefix byte-stable and shows live command progress: date instead of hour in the system prompt, sorted tool arguments, batched image eviction, a matching cache TTL on tools, and \r progress bars with a heartbeat. No executable memory is used.":
        "保持提示前缀字节稳定，并显示实时命令进度：系统提示只保留日期（不含小时）、工具参数排序、图片批量淘汰、工具缓存 TTL 对齐，以及带心跳的 \r 进度条。不使用可执行内存。",

    "About Minis Pro": "关于 Minis Pro",
    "Minis Pro Feedback": "Minis Pro 反馈",
    "Minis Pro is Your Fully Local, Fully Private On-Device Agent.":
        "Minis Pro 是你的全本地、全隐私端侧智能体。",
    "You": "你",
    "Assistant": "助手",
    "Stop sub agents": "停止子代理",

    "System Management": "系统管理",
    "Compact Style": "紧凑样式",
    "Normal Style": "标准样式",
    "Prominent Style": "醒目样式",

    "Use a Kimi Coding API key.": "使用 Kimi Coding API Key。",
    "Override the User-Agent header sent to this endpoint. Leave empty to use the Minis Pro default. Useful for relays that only accept specific clients (e.g. \"claude-cli/1.0\").":
        "覆盖发送到此端点的 User-Agent 请求头。留空则使用 Minis Pro 默认值。适用于只接受特定客户端的中转服务（例如 \"claude-cli/1.0\"）。",

    "Choose what to show when the app starts. \"Auto\" opens a new chat if the last session is older than 15 minutes.":
        "选择启动应用时显示的内容。选择「自动」时，如果上次会话已超过 15 分钟，将打开新对话。",
    "\"Automatic\" uses the system icon which adapts to Dark Mode on iOS 18+.":
        "「自动」使用系统图标，在 iOS 18 及以上会随深色模式变化。",
    "Total is the app's full container size and should match the figure iOS Settings shows for Minis Pro. \"Other\" covers everything not itemized above, so the categories always add up to the total.":
        "总计为应用容器占用，应与 iOS 设置中 Minis Pro 显示的数值一致。上面未列出的内容都计入「其他」，因此各项之和始终等于总计。",

    "This action cannot be undone. All Minis Pro data stored in iCloud will be erased immediately. Other devices signed into the same iCloud account will lose their synced copies on the next sync.\n\nLocal data on this device is safe.":
        "此操作无法撤销。存储在 iCloud 中的所有 Minis Pro 数据将被立即清除。同一 iCloud 账号的其它设备会在下次同步时丢失同步副本。\n\n本机上的本地数据不受影响。",
    "This will permanently delete everything Minis Pro has uploaded to your iCloud account, across ALL of your devices:\n\n• Chat sessions & messages\n• Session files & attachments\n• Skills\n• Provider configurations\n• Environment variables\n\nThis device's local data will NOT be deleted — only the cloud copy. After the wipe, this device will re-upload its local content to a fresh iCloud zone.":
        "这将永久删除 Minis Pro 上传到你 iCloud 账号的全部数据（所有设备上）：\n\n• 对话会话与消息\n• 会话文件与附件\n• 技能\n• 服务商配置\n• 环境变量\n\n本机的本地数据不会被删除 — 只删除云端副本。清除后，本机会把本地内容重新上传到全新的 iCloud 区域。",
    "This will re-download all sync data from iCloud, which may take 10–30 seconds and consume significant network traffic. Wi-Fi is recommended.\n\nYour local sessions, skills, and files are not affected.":
        "这将从 iCloud 重新下载全部同步数据，可能需要 10–30 秒并消耗较多流量，建议使用 Wi-Fi。\n\n本机的会话、技能与文件不受影响。",

    "Backfilling pre-v2 history into v2's shared zone. Already-uploaded records stay on iCloud if you cancel.\n\nIf migration is stuck and retrying doesn't help, Reset Migration Progress clears the local progress so it can start over. Your iCloud data is not deleted.":
        "正在把 v2 之前的历史记录回填到 v2 共享区域。取消时已上传的记录仍会保留在 iCloud。\n\n如果迁移卡住且重试无效，「重置迁移进度」会清除本地进度以便重新开始，不会删除你的 iCloud 数据。",
    "Clears this device's migration progress so it can start over — the phase, the pushed-record ledger and the backfill position.\n\nYour iCloud data is NOT deleted and the v1 zone is untouched. Records already uploaded may be re-sent, which iCloud absorbs harmlessly. Use this when migration is stuck and retrying doesn't help.":
        "清除本机的迁移进度以便重新开始 — 包括阶段、已推送记录台账与回填位置。\n\niCloud 数据不会被删除，v1 区域也不会被改动。已上传的记录可能会重新发送，iCloud 会无害地合并。仅在迁移卡住且重试无效时使用。",
    "This permanently deletes ALL legacy v1 records from iCloud. The cloud copy is gone for good — there is no undo. Other devices that haven't finished migrating yet will lose access to any legacy data they hadn't already pulled locally.\n\nOnly proceed if v2 push is at 100% AND every device of yours has finished migrating.":
        "这将永久删除 iCloud 中的所有旧版 v1 记录。云端副本将彻底消失 — 无法撤销。尚未完成迁移的其它设备将无法再访问它们还没拉到本地的旧数据。\n\n只有确认 v2 推送已达 100% 且你的所有设备都完成迁移后才继续。",
    "v1 records are deleted in batches of 100 as their v2 counterparts are confirmed saved, so iCloud usage doesn't double-up during migration.\n\n⚠️ Force-deleting the v1 zone permanently removes ALL legacy records from iCloud and CANNOT be undone. The cloud copy is gone for good. Only proceed if you've confirmed v2 push is at 100% AND every other device of yours has also finished migrating — peers that haven't yet may lose access to legacy data they hadn't received locally.":
        "每确认保存 100 条对应的 v2 记录，就会删除 100 条 v1 记录，避免迁移期间 iCloud 占用翻倍。\n\n⚠️ 强制删除 v1 区域会永久移除 iCloud 中的所有旧记录，且无法撤销。云端副本将彻底消失。只有确认 v2 推送已达 100% 且你的其它设备都完成迁移后才继续 — 未完成的设备可能丢失尚未收到的旧数据。",

    "%@ returned HTTP %d.": "%@ 返回了 HTTP %d。",
    "%@ returned data that could not be read.": "%@ 返回了无法读取的数据。",
    "The authorization server refused the registration (HTTP %d).": "授权服务器拒绝了注册（HTTP %d）。",
    "Could not save the authorization for the sandbox to read.": "无法保存授权，沙盒无法读取。",
    "The saved authorization could not be verified.": "已保存的授权无法验证。",
    "Sub agent \"%@\" no longer exists — resumed with the built-in agent": "子代理「%@」已不存在 — 已改用内置代理继续。",
    "The agent \"%@\" may have finished or been interrupted. Open to check.": "代理「%@」可能已完成或被中断，打开查看。",

    # Punctuation / numbers: identical in every language, but present so the
    # catalog has no untranslated UI string.
    ".": ".", "/": "/", "00:00": "00:00", "128000": "128000", "·": "·",
    "•": "•", "✨": "✨", "https://…": "https://…", "1": "1",
}

# Renamed brand strings whose catalog entry is produced by copy-with-substitution
# elsewhere; listed here only to keep the report honest if one slips through.
EXTRA_EN = {}


def unescape(s: str) -> str:
    out = []
    i = 0
    while i < len(s):
        c = s[i]
        if c == "\\" and i + 1 < len(s):
            n = s[i + 1]
            if n == "n":
                out.append("\n"); i += 2; continue
            if n == "t":
                out.append("\t"); i += 2; continue
            if n == "r":
                out.append("\r"); i += 2; continue
            if n in ('"', "'", "\\"):
                out.append(n); i += 2; continue
        out.append(c); i += 1
    return "".join(out)


def collect():
    keys = {}
    pats = [re.compile(p) for p in PATTERNS]
    for dp, _, fn in os.walk(ROOT):
        if "MinisTests" in dp or "/Debug" in dp:
            continue
        for f in fn:
            if not f.endswith(".swift"):
                continue
            p = os.path.join(dp, f)
            for i, line in enumerate(open(p, encoding="utf-8", errors="ignore"), 1):
                if line.lstrip().startswith("//"):
                    continue
                for pat in pats:
                    for m in pat.finditer(line):
                        raw = m.group(1)
                        if "\\(" in raw or not raw.strip():
                            continue
                        keys.setdefault(unescape(raw), (p, i))
    return keys


def main():
    dry = "--apply" not in sys.argv
    cat = json.load(open(CAT))
    strings = cat["strings"]
    used = collect()
    missing = [k for k in used if k not in strings]
    nozh = [k for k in used
            if k in strings
            and not ((((strings[k].get("localizations") or {}).get("zh-Hans") or {})
                      .get("stringUnit") or {}).get("value"))]
    todo = sorted(set(missing) | set(nozh))
    untranslated = [k for k in todo if k not in ZH]
    print(f"used={len(used)} missing_entry={len(missing)} missing_zh={len(nozh)} "
          f"to_add={len(todo)} without_translation={len(untranslated)}")
    for k in untranslated:
        print("  NO TRANSLATION:", repr(k), used.get(k))
    added = 0
    for k in todo:
        if k not in ZH:
            continue
        value = ZH[k]
        entry = strings.get(k)
        if entry is None:
            entry = {}
            strings[k] = entry
        entry.setdefault("extractionState", "manual")
        loc = entry.setdefault("localizations", {})
        loc.setdefault("en", {"stringUnit": {"state": "translated", "value": k}})
        loc["zh-Hans"] = {"stringUnit": {"state": "translated", "value": value}}
        entry["localizations"] = {lk: loc[lk] for lk in sorted(loc)}
        added += 1
    if not dry and added:
        json.dump(cat, open(CAT, "w"), ensure_ascii=False, indent=2, separators=(",", " : "))
    print(("APPLIED" if not dry else "DRY"), "entries:", added)


if __name__ == "__main__":
    main()
