//
//  SharedSessionServer.swift
//  Minis - shared sessions over the local network  [T-shared-session-web]
//
//  Lets a computer on the same Wi-Fi use this phone's conversations in a web
//  browser: list the sessions, read one live, and send messages into it. The
//  message runs here, in the same session the phone shows, so phone and
//  computer share one conversation instead of two copies.
//
//  A tiny HTTP/1.1 server on NWListener. Every request needs the access token
//  shown in Settings (it is part of the address), so another device on the
//  network cannot read the chats without it. The server only runs while the
//  switch is on and the app is alive; iOS stops it when the app is suspended.
//
//  Data goes through SessionsOffloadBridge, the same entry points the
//  `minis-sessions` CLI uses, so sending from the browser behaves exactly like
//  a CLI send (queued when the session is busy).
//

import Foundation
import Network
import SwiftUI
import UIKit

final class SharedSessionServer: ObservableObject {
    static let shared = SharedSessionServer()

    static let enabledKey = "sharedSessions.enabled"
    static let tokenKey = "sharedSessions.token"
    static let port: UInt16 = 8848

    @Published private(set) var isRunning = false
    @Published private(set) var lastError: String?

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "minis.shared-session-server")
    private let logger = AppLogger(category: "SharedSessions")

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    /// The access token in every URL. Created once; "Reset" makes a new one.
    var token: String {
        if let t = UserDefaults.standard.string(forKey: Self.tokenKey), !t.isEmpty { return t }
        return resetToken()
    }

    @discardableResult
    func resetToken() -> String {
        let chars = Array("abcdefghjkmnpqrstuvwxyz23456789")
        let t = String((0..<10).map { _ in chars.randomElement()! })
        UserDefaults.standard.set(t, forKey: Self.tokenKey)
        return t
    }

    /// Addresses a computer can open, one per local IPv4 interface.
    var urls: [String] {
        Self.localIPv4Addresses().map { "http://\($0):\(Self.port)/?t=\(token)" }
    }

    // MARK: Lifecycle

    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        on ? start() : stop()
    }

    /// Called at launch and when the app returns to the foreground.
    func startIfEnabled() {
        if isEnabled, listener == nil { start() }
    }

    func start() {
        guard listener == nil else { return }
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let l = try NWListener(using: params, on: NWEndpoint.Port(rawValue: Self.port)!)
            l.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.logger.info("[SharedSessions] listening on \(Self.port)")
                    DispatchQueue.main.async { self.isRunning = true; self.lastError = nil }
                case .failed(let error):
                    self.logger.error("[SharedSessions] listener failed: \(error.localizedDescription)")
                    DispatchQueue.main.async {
                        self.isRunning = false
                        self.lastError = error.localizedDescription
                    }
                    self.queue.async {
                        self.listener?.cancel()
                        self.listener = nil
                    }
                case .cancelled:
                    DispatchQueue.main.async { self.isRunning = false }
                default:
                    break
                }
            }
            l.newConnectionHandler = { [weak self] conn in
                self?.accept(conn)
            }
            listener = l
            l.start(queue: queue)
        } catch {
            logger.error("[SharedSessions] could not start: \(error.localizedDescription)")
            lastError = error.localizedDescription
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    // MARK: Connections

    private func accept(_ conn: NWConnection) {
        conn.start(queue: queue)
        receive(conn, buffer: Data())
    }

    private func receive(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { conn.cancel(); return }
            var buf = buffer
            if let data { buf.append(data) }
            if buf.count > 2_000_000 { conn.cancel(); return }
            if let request = HTTPRequest.parse(buf) {
                // The bridges block on semaphores: never on the main thread,
                // and not on the listener queue either.
                DispatchQueue.global(qos: .userInitiated).async {
                    let response = self.handle(request)
                    conn.send(content: response, completion: .contentProcessed { _ in conn.cancel() })
                }
            } else if isComplete || error != nil {
                conn.cancel()
            } else {
                self.receive(conn, buffer: buf)
            }
        }
    }

    // MARK: Routing

    private func handle(_ req: HTTPRequest) -> Data {
        guard req.query["t"] == token else {
            return Self.response(status: "403 Forbidden", type: "text/plain; charset=utf-8",
                                 body: Data("Wrong or missing access token.".utf8))
        }
        switch (req.method, req.path) {
        case ("GET", "/"):
            return Self.response(status: "200 OK", type: "text/html; charset=utf-8", body: Data(SharedSessionPage.html.utf8))
        case ("GET", "/api/sessions"):
            let dict = SessionsOffloadBridge.querySessions(sessionIds: nil, keywords: nil, startDate: nil,
                                                           endDate: nil, limit: 100)
            return Self.json(dict)
        case ("GET", "/api/messages"):
            guard let sid = req.query["sid"], !sid.isEmpty else { return Self.badRequest() }
            let limit = min(200, Int(req.query["limit"] ?? "") ?? 80)
            // Newest page: ask for the total first, then the tail.
            let head = SessionsOffloadBridge.loadMessages(sessionId: sid, offset: 0, limit: 1, full: false,
                                                          tools: false, startDate: nil, endDate: nil)
            let total = head["total"] as? Int ?? 0
            let page = SessionsOffloadBridge.loadMessages(sessionId: sid, offset: max(0, total - limit), limit: limit,
                                                          full: true, tools: false, startDate: nil, endDate: nil)
            let status = SessionsOffloadBridge.getSessionStatus(sessionId: sid)
            return Self.json(["page": page, "status": status] as NSDictionary)
        case ("POST", "/api/send"):
            guard let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any],
                  let text = (obj["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return Self.badRequest() }
            let sid = obj["sid"] as? String
            let result = SessionsOffloadBridge.sendPrompt(sessionId: sid, prompt: text, attachmentPaths: [],
                                                          modelEntryId: nil, source: "web")
            logger.info("[SharedSessions] send to \(sid?.prefix(8) ?? "new") → \(result["status"] as? String ?? "?")")
            return Self.json(result)
        default:
            return Self.response(status: "404 Not Found", type: "text/plain; charset=utf-8", body: Data("Not found".utf8))
        }
    }

    private static func badRequest() -> Data {
        response(status: "400 Bad Request", type: "text/plain; charset=utf-8", body: Data("Bad request".utf8))
    }

    private static func json(_ obj: NSDictionary) -> Data {
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [])) ?? Data("{}".utf8)
        return response(status: "200 OK", type: "application/json; charset=utf-8", body: data)
    }

    private static func response(status: String, type: String, body: Data) -> Data {
        var head = "HTTP/1.1 \(status)\r\n"
        head += "Content-Type: \(type)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Cache-Control: no-store\r\n"
        head += "Connection: close\r\n\r\n"
        var out = Data(head.utf8)
        out.append(body)
        return out
    }

    // MARK: Addresses

    static func localIPv4Addresses() -> [String] {
        var out: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return out }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            let flags = Int32(p.pointee.ifa_flags)
            if let addr = p.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
               (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 {
                let name = String(cString: p.pointee.ifa_name)
                // Wi-Fi / Ethernet / hotspot bridge; not cellular or VPN tunnels.
                if name.hasPrefix("en") || name.hasPrefix("bridge") {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                                   nil, 0, NI_NUMERICHOST) == 0 {
                        out.append(String(cString: host))
                    }
                }
            }
            ptr = p.pointee.ifa_next
        }
        return out
    }
}

// MARK: - HTTP parsing

private struct HTTPRequest {
    let method: String
    let path: String
    let query: [String: String]
    let body: Data

    /// nil until the whole request (headers + Content-Length body) is in.
    static func parse(_ data: Data) -> HTTPRequest? {
        let sep = Data("\r\n\r\n".utf8)
        guard let range = data.range(of: sep),
              let headText = String(data: data[data.startIndex..<range.lowerBound], encoding: .utf8) else { return nil }
        let lines = headText.components(separatedBy: "\r\n")
        let first = lines.first?.split(separator: " ").map(String.init) ?? []
        guard first.count >= 2 else { return nil }
        var length = 0
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0].lowercased() == "content-length" { length = Int(parts[1]) ?? 0 }
        }
        let bodyStart = range.upperBound
        guard data.count - bodyStart >= length else { return nil }
        let body = data[bodyStart..<(bodyStart + length)]
        let target = first[1]
        var path = target
        var query: [String: String] = [:]
        if let q = target.firstIndex(of: "?") {
            path = String(target[..<q])
            for pair in target[target.index(after: q)...].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
                let key = kv[0].removingPercentEncoding ?? kv[0]
                let value = kv.count > 1 ? (kv[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? kv[1]) : ""
                query[key] = value
            }
        }
        return HTTPRequest(method: first[0], path: path, query: query, body: Data(body))
    }
}

// MARK: - Web page

private enum SharedSessionPage {
    static let html = #"""
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Minis 共享会话</title>
<style>
:root { --bg:#f6f6f4; --panel:#fff; --text:#1d1d1f; --muted:#86868b; --line:#e5e5e2; --accent:#d97757; --user:#efeee9; }
@media (prefers-color-scheme: dark) { :root { --bg:#1c1c1e; --panel:#2c2c2e; --text:#f2f2f7; --muted:#98989d; --line:#3a3a3c; --user:#3a3a3c; } }
* { box-sizing: border-box; }
body { margin:0; font:15px/1.55 -apple-system, BlinkMacSystemFont, "PingFang SC", "Microsoft YaHei", sans-serif; background:var(--bg); color:var(--text); height:100vh; display:flex; }
#side { width:280px; border-right:1px solid var(--line); overflow:auto; background:var(--panel); flex-shrink:0; }
#side h1 { font-size:16px; margin:16px; }
.s { padding:10px 16px; cursor:pointer; border-bottom:1px solid var(--line); }
.s:hover, .s.on { background:var(--user); }
.s .t { font-weight:600; white-space:nowrap; overflow:hidden; text-overflow:ellipsis; }
.s .p { color:var(--muted); font-size:12px; white-space:nowrap; overflow:hidden; text-overflow:ellipsis; }
#main { flex:1; display:flex; flex-direction:column; min-width:0; }
#bar { padding:12px 20px; border-bottom:1px solid var(--line); display:flex; gap:10px; align-items:center; }
#title { font-weight:600; flex:1; white-space:nowrap; overflow:hidden; text-overflow:ellipsis; }
#state { color:var(--accent); font-size:13px; }
#msgs { flex:1; overflow:auto; padding:20px; }
.m { max-width:860px; margin:0 auto 14px; white-space:pre-wrap; word-wrap:break-word; }
.m.user { background:var(--user); padding:10px 14px; border-radius:14px; margin-left:auto; max-width:640px; width:fit-content; }
.m .who { color:var(--muted); font-size:12px; margin-bottom:2px; }
#compose { border-top:1px solid var(--line); padding:12px 20px; display:flex; gap:10px; }
#input { flex:1; min-height:56px; max-height:200px; resize:vertical; padding:10px 12px; border-radius:12px; border:1px solid var(--line); background:var(--panel); color:var(--text); font:inherit; }
button { border:0; border-radius:12px; padding:0 18px; background:var(--accent); color:#fff; font:inherit; cursor:pointer; }
button.ghost { background:transparent; color:var(--accent); border:1px solid var(--line); padding:6px 12px; }
@media (max-width: 700px) { #side { display:none; } body.list #side { display:block; width:100%; } body.list #main { display:none; } }
</style>
</head>
<body>
<div id="side"><h1>Minis 会话</h1><div style="padding:0 16px 10px"><button class="ghost" onclick="newChat()">＋ 新对话</button></div><div id="list"></div></div>
<div id="main">
  <div id="bar"><button class="ghost" onclick="document.body.classList.add('list')">☰</button><div id="title">选择一个会话</div><div id="state"></div></div>
  <div id="msgs"></div>
  <div id="compose"><textarea id="input" placeholder="在电脑上继续这个对话…（Ctrl/⌘ + Enter 发送）"></textarea><button onclick="send()">发送</button></div>
</div>
<script>
const T = new URLSearchParams(location.search).get('t');
let sid = null, lastSig = '';
const q = (p) => p + (p.includes('?') ? '&' : '?') + 't=' + encodeURIComponent(T);
async function api(p, opt) { const r = await fetch(q(p), opt); return r.json(); }
async function loadList() {
  const d = await api('/api/sessions');
  const list = document.getElementById('list'); list.innerHTML = '';
  (d.sessions || []).forEach(s => {
    const el = document.createElement('div'); el.className = 's' + (s.session_id === sid ? ' on' : '');
    el.innerHTML = '<div class="t"></div><div class="p"></div>';
    el.querySelector('.t').textContent = s.title || '新对话';
    el.querySelector('.p').textContent = (s.last_active || '') + ' · ' + (s.preview || '');
    el.onclick = () => { sid = s.session_id; lastSig = ''; document.body.classList.remove('list');
      document.getElementById('title').textContent = s.title || '新对话'; loadList(); loadMsgs(); };
    list.appendChild(el);
  });
}
async function loadMsgs() {
  if (!sid) return;
  const d = await api('/api/messages?sid=' + encodeURIComponent(sid));
  const msgs = (d.page && d.page.messages) || [];
  const st = d.status || {};
  document.getElementById('state').textContent = (st.data && st.data.is_running) ? '正在运行…' : '';
  const sig = msgs.length + ':' + (msgs.length ? msgs[msgs.length - 1].text.length : 0);
  if (sig === lastSig) return; lastSig = sig;
  const box = document.getElementById('msgs');
  const atBottom = box.scrollHeight - box.scrollTop - box.clientHeight < 80;
  box.innerHTML = '';
  msgs.forEach(m => {
    if (!m.text) return;
    const el = document.createElement('div'); el.className = 'm ' + m.role;
    const who = document.createElement('div'); who.className = 'who'; who.textContent = (m.role === 'user' ? '你' : 'Minis') + ' · ' + m.created_at;
    const body = document.createElement('div'); body.textContent = m.text;
    el.appendChild(who); el.appendChild(body); box.appendChild(el);
  });
  if (atBottom) box.scrollTop = box.scrollHeight;
}
async function send() {
  const input = document.getElementById('input'); const text = input.value.trim(); if (!text) return;
  input.value = '';
  const r = await api('/api/send', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ sid, text }) });
  if (r.session_id) sid = r.session_id;
  lastSig = ''; loadList(); setTimeout(loadMsgs, 400);
}
function newChat() { sid = null; lastSig = ''; document.getElementById('title').textContent = '新对话'; document.getElementById('msgs').innerHTML = ''; document.body.classList.remove('list'); }
document.getElementById('input').addEventListener('keydown', e => { if (e.key === 'Enter' && (e.metaKey || e.ctrlKey)) send(); });
loadList(); setInterval(loadMsgs, 2000); setInterval(loadList, 15000);
</script>
</body>
</html>
"""#
}

// MARK: - Settings  [T-shared-session-web]

/// Settings > iCloud Sync > Share Sessions with a Computer.
struct SharedSessionSettingsSection: View {
    @ObservedObject private var server = SharedSessionServer.shared
    @State private var enabled = SharedSessionServer.shared.isEnabled
    @State private var urls: [String] = []

    var body: some View {
        Section {
            Toggle(AppLocalized("Share Sessions with a Computer"), isOn: $enabled)
                .onChange(of: enabled) { on in
                    server.setEnabled(on)
                    refresh()
                }
            if enabled {
                if urls.isEmpty {
                    Text(AppLocalized("Connect to Wi-Fi to get an address."))
                        .foregroundColor(.secondary)
                }
                ForEach(urls, id: \.self) { url in
                    Button {
                        UIPasteboard.general.string = url
                        MinisToast.show(AppLocalized("Copied"), duration: 1.6,
                                        systemImage: CompatSymbol.resolve("doc.on.doc"))
                    } label: {
                        HStack {
                            Text(verbatim: url)
                                .font(.system(size: 13, design: .monospaced))
                                .lineLimit(2)
                            Spacer()
                            Image(systemName: CompatSymbol.resolve("doc.on.doc"))
                        }
                    }
                }
                if let err = server.lastError {
                    Text(verbatim: err).font(.footnote).foregroundColor(.red)
                }
                Button(AppLocalized("Reset Access Address")) {
                    server.resetToken()
                    refresh()
                }
            }
        } header: {
            Text(AppLocalized("Share Sessions with a Computer"))
        } footer: {
            Text(AppLocalized("Open the address in a browser on a computer on the same Wi-Fi to read your conversations and keep chatting in them; messages sent there run on this device in the same session. Works while Minis is open. Anyone with the address can use your sessions — reset it to revoke access."))
        }
        .onAppear { refresh() }
    }

    private func refresh() {
        urls = enabled ? server.urls : []
    }
}
