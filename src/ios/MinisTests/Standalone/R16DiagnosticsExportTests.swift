#!/usr/bin/env swift
// R16 diagnostics export source-contract checks. No XCTest dependency.
//
// The R15 diagnostics ZIP did not contain the crash-*.log files that the crash
// reporter had already written. R16 collects those files separately under
// crash-logs/ while keeping the last running log under logs/ and reusing the
// existing log-kind sanitising.
import Foundation

let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
func source(_ rel: String) -> String {
    (try? String(contentsOf: ios.appendingPathComponent(rel), encoding: .utf8)) ?? ""
}
var failures = 0
func check(_ label: String, _ value: Bool) {
    print(value ? "PASS \(label)" : "FAIL \(label)")
    if !value { failures += 1 }
}

let view = source("Views/Settings/CrashDiagnosticsView.swift")
let export = source("Diagnostics/CrashDiagnosticsExport.swift")
guard let helperStart = export.range(of: "static func crashLogSources(in directory: URL) -> [Source] {"),
      let helperEnd = export.range(of: "\n    /// Zips `folder`", range: helperStart.lowerBound..<export.endIndex) else {
    print("FAIL could not isolate crashLogSources helper")
    exit(1)
}
let helper = String(export[helperStart.lowerBound..<helperEnd.lowerBound])

check("diagnostics export appends crash reports", view.contains("sources.append(contentsOf: CrashDiagnosticsExport.crashLogSources(in: logsDir))"))
check("diagnostics export still keeps the newest running log", view.contains("logs/\\(log.name)") && view.contains("LoggingManager.shared.logFiles().filter({ $0.type == \"running\" })"))
check("crash reports are collected beside running logs", view.contains("private static var logsDir: URL") && view.contains(".appendingPathComponent(\"Logs\", isDirectory: true)"))
check("export happens after both running and crash log sources are added",
      view.range(of: "crashLogSources(in: logsDir)")!.lowerBound < view.range(of: "try CrashDiagnosticsExport.writeBundle(sources")!.lowerBound)
check("UI footer advertises crash reports", view.contains("and the crash reports"))

check("helper lists only crash-*.log names", export.contains("name.hasPrefix(namePrefix), name.hasSuffix(nameSuffix)"))
check("helper uses CrashReporter naming with a non-empty timestamp stem", export.contains("let stem = name.dropFirst(namePrefix.count).dropLast(nameSuffix.count)") && export.contains("return !stem.isEmpty"))
check("helper only collects regular files", export.contains("includingPropertiesForKeys: [.isRegularFileKey]") && export.contains("isRegularFile) == true"))
check("helper uses a dedicated crash-logs path", helper.contains("path: \"crash-logs/\\(url.lastPathComponent)\""))
check("crash reports use log-kind redaction", helper.contains("kind: .log"))
check("crash reports are capped and tail-bounded, preserving stacks", export.contains("static let maxReports = 5") && export.contains("static let tailBytes = 512 * 1024") && helper.contains("tail(of: url, maxBytes: CrashLog.tailBytes)"))
check("missing crash directory or unreadable directory is tolerated", export.contains("try? fm.contentsOfDirectory(") && export.contains(") else { return [] }"))
check("helper does not read unrelated files", !helper.contains("minis-") && !helper.contains("metrickit-"))

check("log kind uses sanitizeLogForExport", export.contains("self == .log ? LogRedaction.sanitizeLogForExport(text) : LogRedaction.sanitizeForExport(text)"))
check("writeBundle sanitises sources before writing", export.contains("Data(source.kind.sanitize(raw).utf8).write(to: url, options: .atomic)"))
check("helper is a real Foundation-only source builder", export.contains("static func crashLogSources(in directory: URL) -> [Source]"))

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
