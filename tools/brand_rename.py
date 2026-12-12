#!/usr/bin/env python3
"""Item 7: user-visible "Minis" -> "Minis Pro".

Exact-string replacements only, scoped to the files that actually render these
strings. Deliberately NOT touched: minis:// URLs, minis- CLI names, bundle ids,
type/class names, the FileProvider root folder name, the MCP client_name, the
User-Agent / X-Title headers, and internal prompt markers.
"""
import sys

R = "/var/minis/workspace/OpenMinis/OpenMinisApp/src/ios/"

EDITS = {
    # --- app/chrome labels -------------------------------------------------
    "Views/Chat/PrintHelper.swift": [
        ('info.jobName = jobName.isEmpty ? "Minis" : jobName',
         'info.jobName = jobName.isEmpty ? "Minis Pro" : jobName'),
    ],
    "Agent/BrowserUse/BrowserUseManager.swift": [
        ('printInfo.jobName = pageTitle.isEmpty ? "Minis" : pageTitle',
         'printInfo.jobName = pageTitle.isEmpty ? "Minis Pro" : pageTitle'),
    ],
    "Agent/Background/AgentLiveActivityManager.swift": [
        ('return name.isEmpty ? "Minis" : name',
         'return name.isEmpty ? "Minis Pro" : name'),
    ],
    # --- chat transcript role labels (export / copy) -----------------------
    "Views/ContentView.swift": [
        ('let role = msg.role == .user ? "User" : "Minis"',
         'let role = msg.role == .user ? AppLocalized("You") : AppLocalized("Minis Pro")'),
        ('Text(AppLocalized("About Minis"))', 'Text(AppLocalized("About Minis Pro"))'),
        ('URLQueryItem(name: "subject", value: "Minis Feedback")',
         'URLQueryItem(name: "subject", value: "Minis Pro Feedback")'),
        ('? "Minis Pro" : SoulStore.cachedMetadata.name',
         '? "Minis Pro" : SoulStore.displayName(for: SoulStore.cachedMetadata.name)'),
        ('soulName = n.isEmpty ? "Minis Pro" : n',
         'soulName = SoulStore.displayName(for: n)'),
    ],
    "Views/Chat/AIChatView.swift": [
        ('? "Minis Pro" : SoulStore.cachedMetadata.name',
         '? "Minis Pro" : SoulStore.displayName(for: SoulStore.cachedMetadata.name)'),
    ],
    "Agent/Session/SoulStore.swift": [
        ('''    @State private var name: String = SoulStore.cachedMetadata.name.isEmpty
        ? "Minis Pro" : SoulStore.cachedMetadata.name''',
         '''    @State private var name: String = SoulStore.displayName(for: SoulStore.cachedMetadata.name)'''),
        ('''                let n = SoulStore.cachedMetadata.name
                name = n.isEmpty ? "Minis Pro" : n''',
         '''                name = SoulStore.displayName(for: SoulStore.cachedMetadata.name)'''),
    ],
    "Agent/MessageList/CollectionViewMessageListV3.swift": [
        ('Text(soulMeta.name.isEmpty ? "Minis Pro" : soulMeta.name)',
         'Text(SoulStore.displayName(for: soulMeta.name))'),
    ],
    "AgentWidget/AgentLiveActivityWidget.swift": [
        ('Text(context.state.soulName.isEmpty ? "Minis Pro" : context.state.soulName)',
         'Text(SoulStore.displayName(for: context.state.soulName))'),
        ('Text(state.soulName.isEmpty ? "Minis Pro" : state.soulName)',
         'Text(SoulStore.displayName(for: state.soulName))'),
    ],
    # --- about / settings --------------------------------------------------
    "Views/Settings/AboutView.swift": [
        ('AppLocalized("Minis is Your Fully Local, Fully Private On-Device Agent.")',
         'AppLocalized("Minis Pro is Your Fully Local, Fully Private On-Device Agent.")'),
    ],
    # --- notifications / dialogs ------------------------------------------
    "Agent/Jobs/ScheduledJobRunner.swift": [
        ('title: AppLocalized("Minis agent")', 'title: AppLocalized("Minis Pro agent")'),
        ('title: AppLocalized("Minis scheduled task")', 'title: AppLocalized("Minis Pro scheduled task")'),
        ('body: String(format: AppLocalized("\\"%@\\" is due. Open Minis to see whether it ran."), name)',
         'body: String(format: AppLocalized("\\"%@\\" is due. Open Minis Pro to see whether it ran."), name)'),
    ],
    "Agent/Jobs/HelperRunner.swift": [
        ('title: AppLocalized("Minis agent")', 'title: AppLocalized("Minis Pro agent")'),
    ],
    "Shared/Config/Confirm/ConfigConfirmationGate.swift": [
        ('"\\(change.items.count) changes need your review — open Minis to approve or reject."',
         '"\\(change.items.count) changes need your review — open Minis Pro to approve or reject."'),
        ('"A change needs your review — open Minis to approve or reject."',
         '"A change needs your review — open Minis Pro to approve or reject."'),
    ],
    "Agent/Intents/ShortcutRunTracker.swift": [
        ('AppLocalized("The Shortcut sent to Minis may not have finished running in the background.',
         'AppLocalized("The Shortcut sent to Minis Pro may not have finished running in the background.'),
        ('AppLocalized("A Shortcut sent to Minis may not have finished.',
         'AppLocalized("A Shortcut sent to Minis Pro may not have finished.'),
    ],
    # --- browser chrome ----------------------------------------------------
    "Agent/BrowserUse/BrowserSheetView.swift": [
        ('AppLocalized("Minis is browsing")', 'AppLocalized("Minis Pro is browsing")'),
    ],
    "Agent/BrowserUse/BrowserManagementView.swift": [
        ('AppLocalized("This will remove all cookies and website data from the Minis browser.")',
         'AppLocalized("This will remove all cookies and website data from the Minis Pro browser.")'),
        ('AppLocalized("Clearing cookies will sign you out of all websites in the Minis browser.")',
         'AppLocalized("Clearing cookies will sign you out of all websites in the Minis Pro browser.")'),
    ],
    # --- terminal / skills / MCP -------------------------------------------
    "Views/Rootfs/ISHTerminalView.swift": [
        ('AppLocalized("Minis Shell")', 'AppLocalized("Minis Pro Shell")'),
    ],
    "Views/Skills/SkillsManagementView.swift": [
        ('AppLocalized("Minis Skills")', 'AppLocalized("Minis Pro Skills")'),
    ],
    "Views/MCP/MCPFormSheet.swift": [
        ("AppLocalized(\"Minis will find this service's sign-in page automatically. No Client ID needed.\")",
         "AppLocalized(\"Minis Pro will find this service's sign-in page automatically. No Client ID needed.\")"),
    ],
    # --- intents (visible in Shortcuts / notification banners) -------------
    "Agent/Intents/AskMinisIntent.swift": [
        ('static var title: LocalizedStringResource = "Ask Minis"',
         'static var title: LocalizedStringResource = "Ask Minis Pro"'),
        ('IntentDescription("Opens Minis, sends your prompt,',
         'IntentDescription("Opens Minis Pro, sends your prompt,'),
        ('requestValueDialog: "What would you like to ask Minis?"',
         'requestValueDialog: "What would you like to ask Minis Pro?"'),
        ('return .result(dialog: "On it — opening Minis.")',
         'return .result(dialog: "On it — opening Minis Pro.")'),
    ],
    "Agent/Intents/MinisShortcutsProvider.swift": [
        ('shortTitle: "Ask Minis"', 'shortTitle: "Ask Minis Pro"'),
    ],
    "Agent/Intents/SendPromptIntent.swift": [
        ('IntentDescription("Sends a prompt to the Minis AI agent.',
         'IntentDescription("Sends a prompt to the Minis Pro AI agent.'),
        ('requestValueDialog: "What would you like to ask Minis?"',
         'requestValueDialog: "What would you like to ask Minis Pro?"'),
        ('AppLocalized("Minis could not accept the prompt', 'AppLocalized("Minis Pro could not accept the prompt'),
        ('title: AppLocalized("Minis Task Started")', 'title: AppLocalized("Minis Pro Task Started")'),
        ('title: AppLocalized("Minis Task Completed")', 'title: AppLocalized("Minis Pro Task Completed")'),
        ('AppLocalized("Minis is still working on it.', 'AppLocalized("Minis Pro is still working on it.'),
        ('Summary("Send \\(\\.$prompt) to Minis")', 'Summary("Send \\(\\.$prompt) to Minis Pro")'),
    ],
    "Agent/Intents/FollowUpSessionIntent.swift": [
        ('IntentDescription("Sends a follow-up prompt to an existing Minis session,',
         'IntentDescription("Sends a follow-up prompt to an existing Minis Pro session,'),
        ('AppLocalized("Minis: Follow-up Sent")', 'AppLocalized("Minis Pro: Follow-up Sent")'),
        ('AppLocalized("Minis: Follow-up Done")', 'AppLocalized("Minis Pro: Follow-up Done")'),
    ],
    "Agent/Intents/RetryRunIntent.swift": [
        ('AppLocalized("Minis: Retrying")', 'AppLocalized("Minis Pro: Retrying")'),
        ('AppLocalized("Minis: Retry Done")', 'AppLocalized("Minis Pro: Retry Done")'),
    ],
    "Agent/Intents/QuickTaskIntent.swift": [
        ('IntentDescription("Runs a predefined Minis task',
         'IntentDescription("Runs a predefined Minis Pro task'),
        ('AppLocalized("Minis: \\(taskName)")', 'AppLocalized("Minis Pro: \\(taskName)")'),
        ('AppLocalized("Minis: \\(taskName) Done")', 'AppLocalized("Minis Pro: \\(taskName) Done")'),
        ('AppLocalized("Minis: \\(capturedTaskName) Done")', 'AppLocalized("Minis Pro: \\(capturedTaskName) Done")'),
        ('Summary("Run \\(\\.$task) in Minis")', 'Summary("Run \\(\\.$task) in Minis Pro")'),
    ],
    "Agent/Intents/ListSessionsIntent.swift": [
        ('IntentDescription("Lists all Minis chat sessions',
         'IntentDescription("Lists all Minis Pro chat sessions'),
    ],
    "Agent/Intents/GetSessionStatusIntent.swift": [
        ('IntentDescription("Gets the current status of a Minis session,',
         'IntentDescription("Gets the current status of a Minis Pro session,'),
    ],
    "Agent/Intents/OpenSessionIntent.swift": [
        ('IntentDescription("Opens a Minis chat session in the app.")',
         'IntentDescription("Opens a Minis Pro chat session in the app.")'),
    ],
    "Shared/AudioTogglePlaybackIntent.swift": [
        ('IntentDescription("Toggles play/pause on Minis audio narration',
         'IntentDescription("Toggles play/pause on Minis Pro audio narration'),
    ],
}

if __name__ == "__main__":
    dry = "--apply" not in sys.argv
    total = 0
    for rel, pairs in EDITS.items():
        p = R + rel
        try:
            s = open(p, encoding="utf-8").read()
        except FileNotFoundError:
            print("MISSING FILE", rel)
            continue
        for old, new in pairs:
            if old not in s:
                print("NOT FOUND in", rel, "->", old[:70])
                continue
            s = s.replace(old, new)
            total += 1
        if not dry:
            open(p, "w", encoding="utf-8").write(s)
    print(("APPLIED" if not dry else "DRY"), total, "replacements")
