//
//  Compat14Core.swift
//  iOS 14 back-compat layer — part 1: non-UI primitives.
//
//  WHY THIS FILE EXISTS
//  The app was written against an iOS 15/16/17 API surface. The `ios14-compat`
//  branch lowers the deployment target to 14.0. Everything in this directory is
//  a *source-compatible* replacement: call sites keep their shape, only the
//  symbol name gains a `compat14` prefix (or is fully rewritten by
//  tools/ios14_migrate.py where a rename cannot express the change).
//
//  RULES FOR THIS DIRECTORY
//  * Only iOS 13/14 API may be used inside these files.
//  * Never annotate anything with @available(iOS 15+) — the whole point is that
//    these symbols exist on 14.
//  * Do not shadow SDK names (no `struct AttributedString`). Prefix instead.
//
//  Coverage: URLSession async, Task.sleep(for:), Date formatting, Font
//  monospaced, @FocusState bridge, text selection no-op.
//

import Foundation
import Combine
import SwiftUI
import UIKit
import AVFoundation
import WebKit

// MARK: - URLSession async data (iOS 15 `data(for:)` / `data(from:)`)
//
// 59 call sites across ~30 files used `try await URLSession.shared.data(for:)`.
// Rewritten by tools/ios14_migrate.py to `compat14Data(for:)`.
// Cancellation is propagated: cancelling the surrounding Task cancels the
// underlying URLSessionTask, which is what the iOS 15 implementation does.

/// Mutable box used to hand the task from the operation closure to `onCancel`.
/// (`withTaskCancellationHandler` runs `onCancel` concurrently, so the task must
/// be reachable from both sides.)
final class Compat14TaskBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T?
    var value: T? {
        get { lock.lock(); defer { lock.unlock() }; return _value }
        set { lock.lock(); _value = newValue; lock.unlock() }
    }
}

extension URLSession {
    /// `URLSession.data(for:)` for iOS 14. The `delegate:` parameter of the iOS 15
    /// API is intentionally absent: no call site in the app passes one, and
    /// `URLSessionTaskDelegate` is itself an iOS 15 type.
    func compat14Data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let box = Compat14TaskBox<URLSessionDataTask>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(Data, URLResponse), Error>) in
                let task = self.dataTask(with: request) { data, response, error in
                    if let error = error {
                        cont.resume(throwing: error)
                        return
                    }
                    guard let data = data, let response = response else {
                        cont.resume(throwing: URLError(.badServerResponse))
                        return
                    }
                    cont.resume(returning: (data, response))
                }
                box.value = task
                task.resume()
            }
        } onCancel: {
            box.value?.cancel()
        }
    }

    /// `URLSession.data(from:)` for iOS 14.
    func compat14Data(from url: URL) async throws -> (Data, URLResponse) {
        try await compat14Data(for: URLRequest(url: url))
    }
}

// MARK: - Task.sleep(for: Duration) — Duration itself is iOS 16.
//
// Call sites used `.seconds(x)` / `.milliseconds(x)`. Migration rewrites
//   Task.sleep(for: .milliseconds(250)) -> Task.compat14Sleep(milliseconds: 250)
//   Task.sleep(for: Self.debounce)      -> Task.compat14Sleep(seconds: Self.debounce)
// where the stored `Duration` constant becomes a `Double` of seconds.

extension Task where Success == Never, Failure == Never {
    static func compat14Sleep(seconds: Double) async throws {
        guard seconds > 0 else { return }
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    static func compat14Sleep(milliseconds: Double) async throws {
        try await compat14Sleep(seconds: milliseconds / 1000.0)
    }
}

// MARK: - Date.now — iOS 15 static property.

extension Date {
    /// Replacement for `Date.now` at the handful of call sites that used it.
    static var compat14Now: Date { Date() }
}

// MARK: - Date.formatted(...) — FormatStyle is iOS 15.
//
// The call sites only ever asked for human-readable date/time strings, so the
// compat layer exposes the same call shape backed by DateFormatter. The enums
// deliberately mirror the SDK spellings (`.abbreviated`, `.shortened`, ...) so
// the migration is a pure rename: `.formatted(date:time:)` ->
// `.compat14Formatted(date:time:)`.

enum Compat14DateStyle {
    case none, short, medium, long, full, abbreviated, numeric, omitted

    var formatterStyle: DateFormatter.Style {
        switch self {
        case .none, .omitted: return .none
        case .short: return .short
        case .medium: return .medium
        case .long: return .long
        case .full: return .full
        case .abbreviated: return .medium   // closest: "Oct 25, 2026"
        case .numeric: return .short        // closest: "10/25/26"
        }
    }
}

enum Compat14TimeStyle {
    case none, short, medium, long, full, standard, shortened, omitted

    var formatterStyle: DateFormatter.Style {
        switch self {
        case .none, .omitted: return .none
        case .short: return .short
        case .medium: return .medium
        case .long: return .long
        case .full: return .full
        case .standard: return .medium
        case .shortened: return .short
        }
    }
}

enum Compat14FormatStyle {
    case dateTime, time, hourMinute, hourMinuteSecond
}

extension Date {
    func compat14Formatted(date: Compat14DateStyle, time: Compat14TimeStyle) -> String {
        let df = DateFormatter()
        df.dateStyle = date.formatterStyle
        df.timeStyle = time.formatterStyle
        if df.dateStyle == .none && df.timeStyle == .none { return "" }
        return df.string(from: self)
    }

    func compat14Formatted(_ style: Compat14FormatStyle) -> String {
        let df = DateFormatter()
        switch style {
        case .dateTime:
            df.dateStyle = .medium
            df.timeStyle = .short
        case .time:
            df.dateStyle = .none
            df.timeStyle = .medium
        case .hourMinute:
            df.dateFormat = "HH:mm"
        case .hourMinuteSecond:
            df.dateFormat = "HH:mm:ss"
        }
        return df.string(from: self)
    }
}

// MARK: - Font.monospaced() — iOS 16.
//
// `Font` cannot be introspected, so there is no shim that can transform an
// arbitrary Font. Migration rewrites the (uniform) call shape instead:
//   .font(.caption.monospaced())            -> .font(.system(.caption, design: .monospaced))
//   .font(.caption2.weight(.bold).monospaced())
//                                           -> .font(.system(.caption2, design: .monospaced).weight(.bold))
// The helper below covers the remaining "give me a monospaced variant of a
// Text style" cases where the source style is known at the call site.

extension Font {
    static func compat14Monospaced(_ style: Font.TextStyle, weight: Font.Weight? = nil) -> Font {
        let base = Font.system(style, design: .monospaced)
        return weight.map { base.weight($0) } ?? base
    }
}

// MARK: - .textSelection(.enabled) — iOS 15.
//
// On iOS 14 there is no SwiftUI text selection at all. The markdown renderer has
// its own UIKit selection path (SelectableMarkdownView), so dropping the
// modifier only loses selection on plain `Text` labels. No-op keeps the call
// site compiling and documents the loss in one place.

extension View {
    func compatTextSelection(_ enabled: Bool = true) -> some View {
        self
    }
}

// MARK: - @FocusState bridge
//
// `@FocusState` + `.focused(_:)` are iOS 15. On iOS 14 programmatic focus has to
// go through UIKit. Call sites are rewritten as:
//     @FocusState private var x: Bool        ->  @State private var x: Bool
//     .focused($x)                           ->  .compat14Focused($x)
// The bridge looks for the nearest text input in the responder hierarchy and
// makes it first responder. It is a heuristic (UIKit gives no other option on
// 14), but the probe sits next to the field it drives, so BFS from the probe's
// superview finds the right control in practice.

extension View {
    /// [T-focus-bridge-two-way] iOS 15+ uses the native `@FocusState` again.
    /// The probe used to run on every OS, and it was one-way and
    /// level-triggered: a user tap never reached the binding (so setting it
    /// to false later changed nothing and the keyboard button did nothing),
    /// and every re-render of a field whose binding was false resigned the
    /// app-wide first responder — the chat composer included.
    @ViewBuilder
    func compat14Focused(_ isFocused: Binding<Bool>) -> some View {
        if #available(iOS 15.0, *) {
            modifier(Compat15FocusBridge(isFocused: isFocused))
        } else {
            self.background(
                Compat14FocusProbe(isFocused: isFocused)
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            )
        }
    }
}

@available(iOS 15.0, *)
struct Compat15FocusBridge: ViewModifier {
    @Binding var isFocused: Bool
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .onAppear {
                guard isFocused else { return }
                DispatchQueue.main.async { focused = true }
            }
            .onChange(of: isFocused) { wanted in
                if focused != wanted { focused = wanted }
            }
            .onChange(of: focused) { has in
                if isFocused != has { isFocused = has }
            }
    }
}

/// iOS 14: drives the nearest UIKit text input. Edge-triggered (acts only
/// when the binding changes) and two-way (begin/end editing on that input is
/// written back to the binding).
struct Compat14FocusProbe: UIViewRepresentable {
    @Binding var isFocused: Bool

    final class Coordinator: NSObject {
        var lastApplied: Bool?
        weak var observedInput: UIView?
        var binding: Binding<Bool>?
        private var tokens: [NSObjectProtocol] = []

        func observe(_ input: UIView) {
            guard observedInput !== input else { return }
            stop()
            observedInput = input
            let center = NotificationCenter.default
            let begin: Notification.Name = input is UITextField
                ? UITextField.textDidBeginEditingNotification : UITextView.textDidBeginEditingNotification
            let end: Notification.Name = input is UITextField
                ? UITextField.textDidEndEditingNotification : UITextView.textDidEndEditingNotification
            tokens.append(center.addObserver(forName: begin, object: input, queue: .main) { [weak self] _ in
                self?.lastApplied = true
                if self?.binding?.wrappedValue == false { self?.binding?.wrappedValue = true }
            })
            tokens.append(center.addObserver(forName: end, object: input, queue: .main) { [weak self] _ in
                self?.lastApplied = false
                if self?.binding?.wrappedValue == true { self?.binding?.wrappedValue = false }
            })
        }

        func stop() {
            tokens.forEach { NotificationCenter.default.removeObserver($0) }
            tokens.removeAll()
        }

        deinit { stop() }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let v = Compat14ProbeView()
        v.isUserInteractionEnabled = false
        let coordinator = context.coordinator
        coordinator.binding = $isFocused
        v.onAttached = { [weak v, weak coordinator] in
            guard let v, let coordinator else { return }
            Compat14FocusProbe.apply(isFocused: isFocused, near: v, coordinator: coordinator)
        }
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.binding = $isFocused
        Compat14FocusProbe.apply(isFocused: isFocused, near: uiView, coordinator: context.coordinator)
    }

    @MainActor
    static func apply(isFocused: Bool, near probe: UIView, coordinator: Coordinator) {
        DispatchQueue.main.async {
            let field = findTextInput(near: probe)
            if let field { coordinator.observe(field) }
            guard coordinator.lastApplied != isFocused else { return }
            coordinator.lastApplied = isFocused
            if isFocused {
                if let field, !field.isFirstResponder { field.becomeFirstResponder() }
            } else if let field, field.isFirstResponder {
                // Only ever resign the field this probe drives.
                field.resignFirstResponder()
            }
        }
    }

    /// Breadth-first search of the sibling/subtree space around the probe.
    @MainActor
    static func findTextInput(near probe: UIView) -> UIView? {
        var level: [UIView] = [probe]
        var depth = 0
        while depth < 6 && !level.isEmpty {
            var next: [UIView] = []
            for v in level {
                if v is UITextField || v is UITextView, v.window != nil, v.isUserInteractionEnabled {
                    return v
                }
                next.append(contentsOf: v.subviews)
                if let sv = v.superview { next.append(sv) }
            }
            level = next
            depth += 1
        }
        return nil
    }

    @MainActor
    static func currentFirstResponder() -> UIResponder? {
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            for window in ws.windows {
                if let r = findResponder(in: window) { return r }
            }
        }
        return nil
    }

    @MainActor
    private static func findResponder(in view: UIView) -> UIResponder? {
        if view.isFirstResponder { return view }
        for sub in view.subviews {
            if let r = findResponder(in: sub) { return r }
        }
        return nil
    }
}

final class Compat14ProbeView: UIView {
    var onAttached: (() -> Void)?
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { onAttached?() }
    }
}

/// Bridges `@FocusState`'s `equals:` form (iOS 15) onto the Bool-based probe.
///
/// iOS 14 call sites look like:
///     @State private var focusedField: Field?
///     .compat14Focused(Compat14FocusBinding.isFocused($focusedField, equals: .key))
/// The getter answers "is this the focused field", the setter moves focus to it
/// (or clears it when the field resigns), which is exactly the iOS 15 semantics.
enum Compat14FocusBinding {
    static func isFocused<T: Equatable>(_ selection: Binding<T?>, equals value: T) -> Binding<Bool> {
        Binding(
            get: { selection.wrappedValue == value },
            set: { focused in
                if focused {
                    selection.wrappedValue = value
                } else if selection.wrappedValue == value {
                    selection.wrappedValue = nil
                }
            }
        )
    }
}

// MARK: - String.LocalizationValue — iOS 15
//
// `AppLocalized(_:)` in Shared/AppLocalization.swift is keyed on
// `String.LocalizationValue`, which is iOS 15. Its two jobs are (a) accept a
// plain literal and (b) accept an interpolated literal, turning the
// interpolation into a format key ("%lld chats") plus arguments. Both are
// expressible with a custom `ExpressibleByStringInterpolation` type, so call
// sites keep their exact spelling:
//
//     AppLocalized("Chats")            // literal
//     AppLocalized("\(n) chats")       // interpolation -> key "%lld chats", args [n]
//
// Resolution goes through NSLocalizedString on the caller-supplied bundle and
// then String(format:) — the same two steps `String(localized:)` performs, and
// the reason the String Catalog entries (which store "%lld chats") keep working.

struct Compat14LocalizationValue {
    /// The localization key, with `%@`/`%lld`-style placeholders where the
    /// source had interpolations.
    let key: String
    /// Values for those placeholders, in source order.
    let arguments: [CVarArg]

    init(_ key: String) {
        self.key = key
        self.arguments = []
    }

    init(key: String, arguments: [CVarArg]) {
        self.key = key
        self.arguments = arguments
    }

    /// The resolved string for `bundle`, or `nil` when the table has no entry
    /// (so callers can fall back to the key itself, like Foundation does).
    func resolved(in bundle: Bundle, comment: StaticString? = nil) -> String {
        let table = bundle.localizedString(forKey: key, value: nil, table: nil)
        // `localizedString(forKey:value:table:)` returns the key when missing;
        // formatting an unknown key would print the placeholders verbatim,
        // which is exactly what Foundation does too.
        guard !arguments.isEmpty else { return table }
        return String(format: table, arguments: arguments)
    }
}

extension Compat14LocalizationValue: ExpressibleByStringLiteral {
    init(stringLiteral value: String) {
        self.init(value)
    }
}

extension Compat14LocalizationValue: ExpressibleByStringInterpolation {
    init(stringInterpolation: StringInterpolation) {
        self.init(key: stringInterpolation.key, arguments: stringInterpolation.arguments)
    }

    struct StringInterpolation: StringInterpolationProtocol {
        var key = ""
        var arguments: [CVarArg] = []

        init(literalCapacity: Int, interpolationCount: Int) {
            key.reserveCapacity(literalCapacity + interpolationCount * 2)
            arguments.reserveCapacity(interpolationCount)
        }

        mutating func appendLiteral(_ literal: String) {
            key += literal
        }

        // The overload set mirrors String.LocalizationValue's format
        // specifiers so the generated keys match the String Catalog.
        mutating func appendInterpolation(_ value: String) {
            key += "%@"
            arguments.append(value)
        }

        mutating func appendInterpolation(_ value: Substring) {
            key += "%@"
            arguments.append(String(value))
        }

        mutating func appendInterpolation(_ value: Int) {
            key += "%lld"
            arguments.append(value)
        }

        mutating func appendInterpolation(_ value: Int64) {
            key += "%lld"
            arguments.append(value)
        }

        mutating func appendInterpolation(_ value: UInt) {
            key += "%llu"
            arguments.append(value)
        }

        mutating func appendInterpolation(_ value: Double) {
            key += "%lf"
            arguments.append(value)
        }

        mutating func appendInterpolation(_ value: CGFloat) {
            key += "%lf"
            arguments.append(Double(value))
        }

        mutating func appendInterpolation(_ value: Bool) {
            key += "%@"
            arguments.append(value ? "true" : "false")
        }

        /// Anything else (enums, optionals, custom structs) is stringified —
        /// the same fallback `String(describing:)` gives the SDK path for
        /// non-CVarArg interpolations.
        mutating func appendInterpolation<T>(_ value: T) {
            key += "%@"
            arguments.append(String(describing: value))
        }
    }
}

// MARK: - WKWebView.callAsyncJavaScript(_:arguments:in:contentWorld:) — iOS 15.
//
// `callAsyncJavaScript` is the only API that runs a JS *function body* — with
// `return`, `await`, and a value handed back through the bridge. It does not
// exist on 14, and `evaluateJavaScript` (iOS 8) evaluates a *script*: a bare
// `return` is a syntax error there, and a Promise cannot be awaited across the
// bridge at all.
//
// The shim therefore, on 14:
//   1. wraps the body in an async IIFE so `return`/`await` are legal,
//   2. parks the settled {ok, value} in a JS-side table keyed by a per-call
//      token (a Promise cannot be observed from Swift),
//   3. polls that table with a 20 ms cadence until it is settled or the
//      deadline passes.
// Values cross the bridge JSON-encoded, which matches what the 15+ API returns
// for the types the app uses (String, numbers, NSDictionary/NSArray). A value
// JSON cannot represent degrades to `String(value)` instead of throwing.
enum Compat14WebKitError: LocalizedError {
    case timeout(TimeInterval)
    case javascript(String)

    var errorDescription: String? {
        switch self {
        case .timeout(let seconds):
            return "JavaScript did not settle within \(Int(seconds))s"
        case .javascript(let message):
            return message
        }
    }
}

extension WKWebView {
    /// `WKWebView.evaluateJavaScript(_:)` bridged to async/await (the async
    /// import of the iOS 8 completion-handler form).
    @MainActor
    func compatEvaluateJavaScript(_ script: String) async throws -> Any? {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Any?, Error>) in
            self.evaluateJavaScript(script) { value, error in
                if let error = error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume(returning: value)
                }
            }
        }
    }

    /// Drop-in for `callAsyncJavaScript(_:arguments:in:contentWorld:)` with an
    /// empty `arguments` dictionary and `.page` world — the only shape used by
    /// the app (BrowserUseManager).
    @MainActor
    func compatCallAsyncJavaScript(_ body: String,
                                   timeout: TimeInterval = 30) async throws -> Any? {
        if #available(iOS 15.0, *) {
            return try await self.callAsyncJavaScript(body, arguments: [:], contentWorld: .page)
        }

        let token = "c14" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let launch = """
        window.__minisCompatEval = window.__minisCompatEval || {};
        (function () {
            var token = '\(token)';
            function settle(ok, value) {
                window.__minisCompatEval[token] = {
                    done: true,
                    ok: ok,
                    value: (value === undefined ? null : value)
                };
            }
            try {
                var p = (async function () {
        \(body)
                })();
                Promise.resolve(p).then(
                    function (v) { settle(true, v); },
                    function (e) { settle(false, String((e && e.message) || e)); }
                );
            } catch (e) {
                settle(false, String((e && e.message) || e));
            }
        })();
        'started';
        """
        _ = try? await compatEvaluateJavaScript(launch)

        let read = """
        (function () {
            var store = window.__minisCompatEval || {};
            var r = store['\(token)'];
            if (!r || !r.done) { return 'PENDING'; }
            delete store['\(token)'];
            if (!r.ok) { return 'ERROR:' + r.value; }
            try { return 'VALUE:' + JSON.stringify(r.value === undefined ? null : r.value); }
            catch (e) { return 'VALUE:' + JSON.stringify(String(r.value)); }
        })()
        """

        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let raw = try await compatEvaluateJavaScript(read)
            if let line = raw as? String {
                if line == "PENDING" {
                    // Still running — poll again.
                } else if line.hasPrefix("ERROR:") {
                    throw Compat14WebKitError.javascript(String(line.dropFirst("ERROR:".count)))
                } else if line.hasPrefix("VALUE:") {
                    let payload = String(line.dropFirst("VALUE:".count))
                    guard let data = payload.data(using: .utf8) else { return nil }
                    return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
                } else {
                    return line
                }
            }
            if Date() >= deadline {
                throw Compat14WebKitError.timeout(timeout)
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

// MARK: - Locale.Language.languageCode — iOS 16
//
// iOS 16 exposes `Locale.language` (a `Locale.Language`) with
// `.languageCode`/`.script`/`.region`. On 14 the same information has to be
// taken out of the identifier, which is exactly what the 16 accessors parse
// anyway. Parsing (rather than the deprecated `Locale.languageCode`) keeps the
// build warning-free.

extension Locale {
    /// Bare language subtag — "en" for "en-US", "zh" for "zh-Hans-CN".
    var compat14LanguageCode: String? {
        // Legacy identifiers use "_" and may carry a "@keyword" suffix.
        var raw = identifier.replacingOccurrences(of: "_", with: "-")
        if let at = raw.firstIndex(of: "@") {
            raw = String(raw[raw.startIndex..<at])
        }
        guard let first = raw.split(separator: "-").first, !first.isEmpty else { return nil }
        let code = String(first).lowercased()
        // "und" (undetermined) is the BCP-47 placeholder; report it as unknown.
        return code == "und" ? nil : code
    }
}

// MARK: - URLSession.bytes(for:) / AsyncBytes.lines — iOS 15
//
// The streaming LLM providers consume every response as `AsyncBytes.lines`:
// one SSE line at a time, delivered while the body is still arriving (token
// streaming depends on that — buffering the whole body would stall the chat
// until the last byte).
//
// iOS 14 has no async body stream, so `Compat14BytesLoader` is a
// `URLSessionDataDelegate` that splits incoming chunks on `\n` and yields
// complete lines through an `AsyncThrowingStream`. The stream is single-pass,
// exactly like `AsyncBytes`, and cancelling the consumer (breaking out of the
// `for try await`) cancels the task via `onTermination`.

struct Compat14AsyncBytes {
    fileprivate let loader: Compat14BytesLoader

    /// The body as `String` lines, without their terminators.
    var lines: Compat14LineSequence { Compat14LineSequence(stream: loader.lineStream) }
}

struct Compat14LineSequence: AsyncSequence {
    typealias Element = String
    let stream: AsyncThrowingStream<String, Error>

    func makeAsyncIterator() -> AsyncThrowingStream<String, Error>.AsyncIterator {
        stream.makeAsyncIterator()
    }
}

final class Compat14BytesLoader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let request: URLRequest
    private let configuration: URLSessionConfiguration
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var lineBuffer = Data()
    private var responseContinuation: CheckedContinuation<URLResponse, Error>?

    let lineStream: AsyncThrowingStream<String, Error>
    private let continuation: AsyncThrowingStream<String, Error>.Continuation

    /// `lineStream` is created in the initialiser (before the task starts) so
    /// data arriving before the first `makeAsyncIterator()` is buffered, not
    /// lost. `self` cannot be captured inside a stored-property initialiser
    /// expression, so the termination handler is attached right after
    /// `super.init()`.
    init(request: URLRequest, configuration: URLSessionConfiguration) {
        self.request = request
        self.configuration = configuration
        var captured: AsyncThrowingStream<String, Error>.Continuation?
        self.lineStream = AsyncThrowingStream<String, Error> { continuation in
            captured = continuation
        }
        // The build closure above runs synchronously, so the continuation exists.
        self.continuation = captured!
        super.init()
        // `AsyncThrowingStream` itself has no `onTermination` setter — only its
        // continuation does.
        self.continuation.onTermination = { [weak self] _ in
            self?.cancel()
        }
    }

    /// Starts the task and suspends until the response head arrives, so the
    /// caller can inspect the status code before consuming the body — the same
    /// contract as `URLSession.bytes(for:)`.
    func start() async throws -> URLResponse {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URLResponse, Error>) in
            responseContinuation = continuation
            let queue = OperationQueue()
            queue.maxConcurrentOperationCount = 1
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
            self.session = session
            let task = session.dataTask(with: request)
            self.task = task
            task.resume()
        }
    }

    // MARK: URLSessionDataDelegate

    func urlSession(_ session: URLSession,
                    dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        responseContinuation?.resume(returning: response)
        responseContinuation = nil
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lineBuffer.append(data)
        emitBufferedLines()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        // A final line without a trailing newline still counts.
        if !lineBuffer.isEmpty, let line = String(data: lineBuffer, encoding: .utf8) {
            self.continuation.yield(line)
        }
        lineBuffer.removeAll()
        if let error = error {
            self.continuation.finish(throwing: error)
        } else {
            self.continuation.finish()
        }
        session.finishTasksAndInvalidate()
        self.task = nil
        self.session = nil
    }

    // MARK: Internals

    private func emitBufferedLines() {
        while let newline = lineBuffer.firstIndex(of: 0x0A) {
            var lineData = lineBuffer[lineBuffer.startIndex..<newline]
            lineBuffer.removeSubrange(lineBuffer.startIndex...newline)
            if lineData.last == 0x0D { lineData = lineData.dropLast() }
            if let line = String(data: Data(lineData), encoding: .utf8) {
                self.continuation.yield(line)
            }
        }
    }

    private func cancel() {
        task?.cancel()
        session?.invalidateAndCancel()
        task = nil
        session = nil
    }
}

extension URLSession {
    /// `URLSession.bytes(for:delegate:)` for iOS 14. The `delegate:` parameter is
    /// intentionally absent: no call site passes one and `URLSessionTaskDelegate`
    /// is itself an iOS 15 type.
    func compat14Bytes(for request: URLRequest) async throws -> (Compat14AsyncBytes, URLResponse) {
        let loader = Compat14BytesLoader(request: request, configuration: configuration)
        let response = try await loader.start()
        return (Compat14AsyncBytes(loader: loader), response)
    }
}

// MARK: - NotificationCenter.notifications(named:) — iOS 15
//
// The async notification sequence is iOS 15; `addObserver` is not. The wrapper
// mirrors the 15 API closely enough for the scheduler's `for await note in seq`
// (including `note.object`), and tears the observer down when the consuming
// task is cancelled — that cancellation is the only reason the scheduler ever
// stops listening.

extension NotificationCenter {
    func compat14Notifications(named name: Notification.Name,
                               object: AnyObject? = nil) -> AsyncStream<Notification> {
        AsyncStream { continuation in
            let token = addObserver(forName: name, object: object, queue: nil) { note in
                continuation.yield(note)
            }
            continuation.onTermination = { [weak self] _ in
                self?.removeObserver(token)
            }
        }
    }
}

// MARK: - Key window — `UIWindowScene.keyWindow` is iOS 15
//
// Every "present from the top-most window" helper used
// `connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first`,
// which is the iOS 15 accessor. On 14 the key window is whatever visible window
// reports `isKeyWindow`.

enum Compat14AppWindow {
    /// The key window across all scenes, or the first visible window when no
    /// window claims key status (e.g. during a transition).
    static var key: UIWindow? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        return windows.first(where: { $0.isKeyWindow })
            ?? windows.first(where: { !$0.isHidden })
    }
}

// MARK: - UIKeyCommand.wantsPriorityOverSystemBehavior — iOS 15

extension UIKeyCommand {
    /// Marks the command as outranking the system's own bindings (iOS 15+).
    /// Below 15 the property does not exist, so the terminal's ctrl/alt
    /// commands fall back to the pre-15 behaviour: the system wins for keys it
    /// claims (⌘ shortcuts it does not use are unaffected).
    func compat14PrioritizeOverSystem() {
        if #available(iOS 15.0, *) {
            wantsPriorityOverSystemBehavior = true
        }
    }
}

// MARK: - Decimal formatting — `FormatStyle` is iOS 15
//
// `Decimal.formatted(_:)` does not exist below 15. The three shapes used by
// the quota UI map straight onto NumberFormatter.

extension Decimal {
    /// `.number` style with the locale's separators.
    func compat14DecimalString(locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = locale
        return formatter.string(from: self as NSDecimalNumber) ?? "\(self)"
    }

    /// `.currency(code:)` — symbol and minor digits of `code`, no conversion.
    func compat14CurrencyString(code: String, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        formatter.locale = locale
        return formatter.string(from: self as NSDecimalNumber) ?? "\(self)"
    }

    /// `.number.notation(.compactName)` — 1.2K / 3.4M / 5.6B, one decimal.
    func compat14CompactDecimalString(locale: Locale = .current) -> String {
        let value = (self as NSDecimalNumber).doubleValue
        let magnitude = abs(value)
        let divisor: Double
        let suffix: String
        switch magnitude {
        case 1_000_000_000...:
            divisor = 1_000_000_000; suffix = "B"
        case 1_000_000...:
            divisor = 1_000_000; suffix = "M"
        case 1_000...:
            divisor = 1_000; suffix = "K"
        default:
            return compat14DecimalString(locale: locale)
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = locale
        formatter.maximumFractionDigits = 1
        formatter.minimumFractionDigits = 0
        let scaled = (value / divisor) as NSNumber
        let text = formatter.string(from: scaled) ?? "\(value / divisor)"
        return text + suffix
    }
}

// MARK: - AVAsset metadata — `load(_:)` / `loadTracks(withMediaType:)` are iOS 15
//
// The synchronous accessors are deprecated on 16+ but present all the way back
// to iOS 4; they are what the async loaders are implemented on top of. Kept in
// one place so the call sites stay declarative.

enum Compat14MediaLoader {
    /// `AVAsset.load(.duration)`, or nil when the duration is not usable.
    static func duration(of asset: AVAsset) -> CMTime? {
        let value = asset.duration
        return value.isValid ? value : nil
    }

    /// `AVAsset.load(.tracks)`.
    static func tracks(of asset: AVAsset) -> [AVAssetTrack] {
        asset.tracks
    }

    /// `AVAsset.loadTracks(withMediaType:)`.
    static func tracks(of asset: AVAsset, mediaType: AVMediaType) -> [AVAssetTrack] {
        asset.tracks(withMediaType: mediaType)
    }

    /// `AVAssetTrack.load(.formatDescriptions)`.
    static func formatDescriptions(of track: AVAssetTrack) -> [CMFormatDescription] {
        (track.formatDescriptions as? [CMFormatDescription]) ?? []
    }

    /// `AVAssetTrack.load(.naturalSize)`.
    static func naturalSize(of track: AVAssetTrack) -> CGSize {
        track.naturalSize
    }
}

// MARK: - Publisher.values — iOS 15
//
// `Publisher.values` (an `AsyncPublisher`) is iOS 15. Bridging through
// `AsyncStream` + `sink` gives the same element sequence on 14: the
// subscription is cancelled when the consumer stops (task cancellation, or
// breaking out of the `for await`).

struct Compat14AsyncPublisher<Upstream: Publisher>: AsyncSequence {
    typealias Element = Upstream.Output
    typealias AsyncIterator = AsyncStream<Upstream.Output>.AsyncIterator

    let stream: AsyncStream<Upstream.Output>

    func makeAsyncIterator() -> AsyncStream<Upstream.Output>.AsyncIterator {
        stream.makeAsyncIterator()
    }
}

extension Publisher {
    /// `self.values` for iOS 14. Completion of the upstream finishes the stream.
    var compat14Values: Compat14AsyncPublisher<Self> {
        // The subscription lives in a box: `onTermination` is a @Sendable
        // closure, so it may not capture a mutable local.
        let box = Compat14TaskBox<AnyCancellable>()
        let stream = AsyncStream<Self.Output> { continuation in
            box.value = self.sink(
                receiveCompletion: { _ in continuation.finish() },
                receiveValue: { continuation.yield($0) }
            )
            continuation.onTermination = { _ in box.value?.cancel() }
        }
        return Compat14AsyncPublisher(stream: stream)
    }
}
