import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

#if !os(Linux)
/// Adapter that implements HTTPClient protocol using URLSession.
///
/// iOS 14 port (branch ios14-compat)
/// ----------------------------------
/// Upstream SwiftAnthropic declares `platforms: [.iOS(.v15)]` because this file
/// used two iOS 15 APIs:
///
///   * `URLSession.data(for:)`   -> replaced by a continuation over dataTask
///   * `URLSession.bytes(for:)` + `AsyncBytes.lines`
///                               -> replaced by a URLSessionDataDelegate that
///                                  carves the byte stream into lines itself
///
/// Nothing else in the package needs 15: the `HTTPClient` protocol is async but
/// async/await itself back-deploys to iOS 13, and `AsyncThrowingStream` is
/// available from iOS 13 via the concurrency runtime. That is why patching only
/// this one file (plus the `platforms:` line in Package.swift) is enough.
///
/// The public surface is unchanged, so the app's `import SwiftAnthropic` call
/// sites do not move.
public class URLSessionHTTPClientAdapter: HTTPClient {

  /// Initializes a new URLSessionHTTPClientAdapter with the provided URLSession
  /// - Parameter urlSession: The URLSession instance to use. Defaults to `URLSession.shared`.
  public init(urlSession: URLSession = .shared) {
    self.urlSession = urlSession
  }

  /// Fetches data for a given HTTP request
  /// - Parameter request: The HTTP request to perform
  /// - Returns: A tuple containing the data and HTTP response
  public func data(for request: HTTPRequest) async throws -> (Data, HTTPResponse) {
    let urlRequest = try createURLRequest(from: request)

    let (data, urlResponse) = try await compatData(for: urlRequest)

    guard let httpURLResponse = urlResponse as? HTTPURLResponse else {
      throw URLError(.badServerResponse) // Or a custom error
    }

    let response = HTTPResponse(
      statusCode: httpURLResponse.statusCode,
      headers: convertHeaders(httpURLResponse.allHeaderFields))

    return (data, response)
  }

  /// Fetches a byte stream for a given HTTP request
  /// - Parameter request: The HTTP request to perform
  /// - Returns: A tuple containing the byte stream and HTTP response
  public func bytes(for request: HTTPRequest) async throws -> (HTTPByteStream, HTTPResponse) {
    let urlRequest = try createURLRequest(from: request)

    let delegate = Compat14LineStreamDelegate()
    let session = URLSession(configuration: urlSession.configuration,
                             delegate: delegate,
                             delegateQueue: nil)
    let task = session.dataTask(with: urlRequest)

    let stream = AsyncThrowingStream<String, Error> { continuation in
      delegate.attach(continuation: continuation, task: task, session: session)
      task.resume()
    }

    let httpURLResponse = try await delegate.waitForResponse()
    let response = HTTPResponse(
      statusCode: httpURLResponse.statusCode,
      headers: convertHeaders(httpURLResponse.allHeaderFields))

    return (.lines(stream), response)
  }

  private let urlSession: URLSession

  // MARK: - iOS 14 replacements for the two async URLSession entry points

  private func compatData(for urlRequest: URLRequest) async throws -> (Data, URLResponse) {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Data, URLResponse), Error>) in
      let task = urlSession.dataTask(with: urlRequest) { data, response, error in
        if let error = error {
          continuation.resume(throwing: error)
          return
        }
        guard let data = data, let response = response else {
          continuation.resume(throwing: URLError(.badServerResponse))
          return
        }
        continuation.resume(returning: (data, response))
      }
      task.resume()
    }
  }

  /// Converts our HTTPRequest to URLRequest
  /// - Parameter request: Our HTTPRequest
  /// - Returns: URLRequest
  private func createURLRequest(from request: HTTPRequest) throws -> URLRequest {
    var urlRequest = URLRequest(url: request.url)
    urlRequest.httpMethod = request.method.rawValue

    for (key, value) in request.headers {
      urlRequest.setValue(value, forHTTPHeaderField: key)
    }

    urlRequest.httpBody = request.body

    return urlRequest
  }

  /// Converts HTTPURLResponse headers to a dictionary [String: String]
  /// - Parameter headers: The headers from HTTPURLResponse (i.e. `allHeaderFields`)
  /// - Returns: Dictionary of header name-value pairs
  private func convertHeaders(_ headers: [AnyHashable: Any]) -> [String: String] {
    var result = [String: String]()
    for (key, value) in headers {
      if let keyString = key as? String, let valueString = value as? String {
        result[keyString] = valueString
      }
    }
    return result
  }
}

/// Feeds `AsyncThrowingStream<String, Error>` from a URLSessionDataDelegate,
/// reproducing `AsyncBytes.lines` on iOS 14.
///
/// Lines are split on `\n` and the trailing `\r` of a CRLF pair is dropped, which
/// is what `AsyncLineSequence` does. A final line without a newline is flushed on
/// completion.
///
/// [T-stream-open-timeout] `waitForResponse()` is made cancellation-aware here
/// for the same reason `Compat14BytesLoader.start()` is: the wait for the
/// response head happens BEFORE the caller owns a stream, so it is the one
/// window no watchdog in the app covers. Cancelling the surrounding Task (Stop,
/// model switch, provider fallback) used to leave this await — and the
/// URLSession behind it — alive until the session's own 600 s timeout.
private final class Compat14LineStreamDelegate: NSObject, URLSessionDataDelegate {
  private var buffer = Data()
  private var responseContinuation: CheckedContinuation<HTTPURLResponse, Error>?
  private var streamContinuation: AsyncThrowingStream<String, Error>.Continuation?
  private weak var task: URLSessionDataTask?
  private var session: URLSession?
  /// Guards the head handshake. The delegate callbacks arrive on the session's
  /// own queue while `waitForResponse()` is resumed from the caller's task and
  /// from the cancellation handler, so this state cannot live unprotected.
  private let stateLock = NSLock()
  /// The already-decided outcome of the head wait. Set exactly once, by
  /// `resolveHead`; a later `waitForResponse()` replays it instead of parking.
  private var headOutcome: Result<HTTPURLResponse, Error>?
  private var cancelRequested = false

  func attach(continuation: AsyncThrowingStream<String, Error>.Continuation,
              task: URLSessionDataTask,
              session: URLSession) {
    self.streamContinuation = continuation
    self.task = task
    self.session = session
  }

  /// [T-stream-open-timeout] Cancelling the awaiting Task cancels the request
  /// and settles this with `URLError(.cancelled)` instead of parking for ever.
  func waitForResponse() async throws -> HTTPURLResponse {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        stateLock.lock()
        if let settled = headOutcome {
          stateLock.unlock()
          return continuation.resume(with: settled)
        }
        if cancelRequested {
          stateLock.unlock()
          continuation.resume(throwing: URLError(.cancelled))
          return
        }
        responseContinuation = continuation
        stateLock.unlock()
      }
    } onCancel: {
      self.cancelHeadWait()
    }
  }

  /// Exactly one resume: the head, a transport error, and cancellation all
  /// funnel through here (a second resume of a CheckedContinuation traps).
  /// The outcome is remembered so a repeat `waitForResponse()` gets the same
  /// answer rather than waiting for a head that has already been decided.
  @discardableResult
  private func resolveHead(_ result: Result<HTTPURLResponse, Error>) -> Bool {
    stateLock.lock()
    guard headOutcome == nil else { stateLock.unlock(); return false }
    headOutcome = result
    let continuation = responseContinuation
    responseContinuation = nil
    stateLock.unlock()
    guard let continuation else { return true }
    continuation.resume(with: result)
    return true
  }

  private func cancelHeadWait() {
    stateLock.lock()
    cancelRequested = true
    let session = self.session
    self.session = nil
    let task = self.task
    self.task = nil
    stateLock.unlock()
    task?.cancel()
    session?.invalidateAndCancel()
    _ = resolveHead(.failure(URLError(.cancelled)))
  }

  func urlSession(_ session: URLSession,
                  dataTask: URLSessionDataTask,
                  didReceive response: URLResponse,
                  completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
    if let http = response as? HTTPURLResponse {
      completionHandler(resolveHead(.success(http)) ? .allow : .cancel)
    } else {
      _ = resolveHead(.failure(URLError(.badServerResponse)))
      completionHandler(.cancel)
    }
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    buffer.append(data)
    drainLines()
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    if let error = error {
      streamContinuation?.finish(throwing: error)
    } else {
      if !buffer.isEmpty, let line = String(data: buffer, encoding: .utf8) {
        streamContinuation?.yield(line.hasSuffix("\r") ? String(line.dropLast()) : line)
        buffer.removeAll()
      }
      streamContinuation?.finish()
    }
    streamContinuation = nil
    // Settles the open when the connection died before the head.
    _ = resolveHead(.failure(error ?? URLError(.badServerResponse)))
    session.finishTasksAndInvalidate()
  }

  private func drainLines() {
    while let newline = buffer.firstIndex(of: 0x0A) {
      let lineData = buffer[buffer.startIndex..<newline]
      buffer.removeSubrange(buffer.startIndex...newline)
      guard var line = String(data: lineData, encoding: .utf8) else { continue }
      if line.hasSuffix("\r") { line = String(line.dropLast()) }
      streamContinuation?.yield(line)
    }
  }
}
#endif
