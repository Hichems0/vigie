import Foundation
import Network

/// Small HTTP server for the live view: a web page plus an MJPEG stream that Safari on the
/// iPhone shows in a plain <img>. Only Tailscale peers (100.64.0.0/10, fd7a:115c:a1e0::/48)
/// and this Mac itself may connect, and every request needs the secret token from the link.
final class LiveServer {
    static let port: UInt16 = 8090
    static let maxViewers = 4

    /// Number of open video streams (the camera must run while > 0). Called on the server queue.
    var onViewersChanged: ((Int) -> Void)?
    /// "arm", "disarm" or "photo" from the page buttons. Called on the server queue.
    var onAction: ((String) -> Void)?
    /// JSON object with the current state. Called on the server queue.
    var statusJSON: (() -> Data)?
    /// nil when listening, else a readable error. Called on the server queue.
    var onStateChanged: ((String?) -> Void)?

    private let queue = DispatchQueue(label: "app.vigie.live")
    private var listener: NWListener?
    private var wanted = false
    private var streams: [ObjectIdentifier: Stream] = [:]
    private var janitor: DispatchSourceTimer?

    private final class Stream {
        let connection: NWConnection
        let started = Date()
        var busySince: Date?
        init(_ connection: NWConnection) { self.connection = connection }
    }

    // MARK: Lifecycle

    func start() {
        queue.async {
            self.wanted = true
            self.listen()
            if self.janitor == nil {
                let t = DispatchSource.makeTimerSource(queue: self.queue)
                t.schedule(deadline: .now() + 10, repeating: 10)
                t.setEventHandler { [weak self] in self?.dropStaleStreams() }
                t.resume()
                self.janitor = t
            }
        }
    }

    func stop() {
        queue.async {
            self.wanted = false
            self.listener?.cancel()
            self.listener = nil
            for stream in self.streams.values { stream.connection.cancel() }
            self.streams.removeAll()
            self.onViewersChanged?(0)
            self.onStateChanged?("live view is off")
        }
    }

    private func listen() {
        guard wanted, listener == nil else { return }
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: Self.port)!)
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.onStateChanged?(nil)
                case .failed(let error):
                    self.onStateChanged?("live view could not start: \(error.localizedDescription)")
                    self.listener?.cancel()
                    self.listener = nil
                    self.queue.asyncAfter(deadline: .now() + 30) { self.listen() }
                default:
                    break
                }
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            onStateChanged?("live view could not start: \(error.localizedDescription)")
            queue.asyncAfter(deadline: .now() + 30) { self.listen() }
        }
    }

    // MARK: Frames

    /// Sends one JPEG to every open stream. Slow viewers skip frames instead of queueing them.
    func broadcast(_ jpeg: Data) {
        queue.async {
            guard !self.streams.isEmpty else { return }
            var part = Data("--vigieframe\r\nContent-Type: image/jpeg\r\nContent-Length: \(jpeg.count)\r\n\r\n".utf8)
            part.append(jpeg)
            part.append(Data("\r\n".utf8))
            for stream in self.streams.values where stream.busySince == nil {
                stream.busySince = Date()
                stream.connection.send(content: part, completion: .contentProcessed { [weak self, weak stream] error in
                    guard let self, let stream else { return }
                    stream.busySince = nil
                    if error != nil { self.close(stream.connection) }
                })
            }
        }
    }

    private func dropStaleStreams() {
        let now = Date()
        for stream in streams.values {
            let stuck = stream.busySince.map { now.timeIntervalSince($0) > 20 } ?? false
            // The page reconnects by itself, so a long stream is simply renewed (and a forgotten tab stops).
            if stuck || now.timeIntervalSince(stream.started) > 600 { close(stream.connection) }
        }
    }

    // MARK: HTTP

    private func accept(_ connection: NWConnection) {
        guard Self.isAllowed(connection.endpoint) else {
            connection.cancel()
            return
        }
        connection.start(queue: queue)
        readRequest(connection, Data())
    }

    private func readRequest(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                self.handle(connection, head: String(decoding: buffer[..<end.lowerBound], as: UTF8.self))
            } else if error != nil || complete || buffer.count > 16_384 {
                connection.cancel()
            } else {
                self.readRequest(connection, buffer)
            }
        }
    }

    private func handle(_ connection: NWConnection, head: String) {
        let parts = (head.components(separatedBy: "\r\n").first ?? "").split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET", let url = URLComponents(string: String(parts[1])) else {
            respond(connection, 400, "text/plain", Data("Bad request".utf8))
            return
        }
        var query: [String: String] = [:]
        for item in url.queryItems ?? [] { query[item.name] = item.value ?? "" }
        guard let key = query["k"], Self.sameSecret(key, Settings.liveToken) else {
            respond(connection, 403, "text/html; charset=utf-8", Data(Self.forbiddenPage.utf8))
            return
        }
        switch url.path {
        case "/", "/index.html":
            respond(connection, 200, "text/html; charset=utf-8", Data(Self.page.utf8))
        case "/stream":
            openStream(connection)
        case "/status":
            respond(connection, 200, "application/json", statusJSON?() ?? Data("{}".utf8))
        case "/action":
            let action = query["do"] ?? ""
            guard ["arm", "disarm", "photo"].contains(action) else {
                respond(connection, 400, "application/json", Data(#"{"ok":false}"#.utf8))
                return
            }
            onAction?(action)
            respond(connection, 200, "application/json", Data(#"{"ok":true}"#.utf8))
        default:
            respond(connection, 404, "text/plain", Data("Not found".utf8))
        }
    }

    private func respond(_ connection: NWConnection, _ code: Int, _ type: String, _ body: Data) {
        let reason = [200: "OK", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 503: "Service Unavailable"][code] ?? "OK"
        var data = Data(("HTTP/1.1 \(code) \(reason)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\n"
            + Self.commonHeaders + "Connection: close\r\n\r\n").utf8)
        data.append(body)
        connection.send(content: data, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func openStream(_ connection: NWConnection) {
        guard streams.count < Self.maxViewers else {
            respond(connection, 503, "text/plain", Data("Too many viewers".utf8))
            return
        }
        let header = "HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace; boundary=vigieframe\r\n"
            + Self.commonHeaders + "Connection: close\r\n\r\n"
        connection.send(content: Data(header.utf8), completion: .contentProcessed { _ in })
        streams[ObjectIdentifier(connection)] = Stream(connection)
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            switch state {
            case .failed, .cancelled: self.close(connection)
            default: break
            }
        }
        watchForClose(connection)
        onViewersChanged?(streams.count)
    }

    /// The viewer never sends anything after the request: any read result means it left.
    private func watchForClose(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] _, _, complete, error in
            guard let self else { return }
            if complete || error != nil {
                self.close(connection)
            } else {
                self.watchForClose(connection)
            }
        }
    }

    private func close(_ connection: NWConnection) {
        let removed = streams.removeValue(forKey: ObjectIdentifier(connection)) != nil
        connection.cancel()
        if removed { onViewersChanged?(streams.count) }
    }

    // MARK: Access control

    static func isAllowed(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else { return false }
        switch host {
        case .ipv4(let address):
            return isAllowedIPv4([UInt8](address.rawValue))
        case .ipv6(let address):
            let b = [UInt8](address.rawValue)
            guard b.count == 16 else { return false }
            if address == .loopback { return true }
            if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xff && b[11] == 0xff {
                return isAllowedIPv4(Array(b[12..<16]))  // IPv4-mapped
            }
            return b[0] == 0xfd && b[1] == 0x7a && b[2] == 0x11 && b[3] == 0x5c && b[4] == 0xa1 && b[5] == 0xe0
        default:
            return false
        }
    }

    static func isAllowedIPv4(_ b: [UInt8]) -> Bool {
        guard b.count == 4 else { return false }
        return b == [127, 0, 0, 1] || (b[0] == 100 && (b[1] & 0xC0) == 64)
    }

    static func sameSecret(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count, !y.isEmpty else { return false }
        var diff: UInt8 = 0
        for i in 0..<x.count { diff |= x[i] ^ y[i] }
        return diff == 0
    }

    /// This Mac's Tailscale address, if Tailscale is connected.
    static func tailscaleIPv4() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var fallback: String?
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let sa = entry.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            var address = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            let b = withUnsafeBytes(of: &address) { Array($0) }
            guard b[0] == 100, (b[1] & 0xC0) == 64 else { continue }
            let text = "\(b[0]).\(b[1]).\(b[2]).\(b[3])"
            if String(cString: entry.pointee.ifa_name).hasPrefix("utun") { return text }
            fallback = fallback ?? text
        }
        return fallback
    }

    static func link() -> String? {
        guard let ip = tailscaleIPv4() else { return nil }
        return "http://\(ip):\(port)/?k=\(Settings.liveToken)"
    }

    // MARK: Pages

    private static let commonHeaders = "Cache-Control: no-store\r\nPragma: no-cache\r\nX-Frame-Options: DENY\r\n"
        + "Referrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\n"

    private static let forbiddenPage = """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
        <body style="font:16px -apple-system,sans-serif;background:#0b0d10;color:#e6e8eb;padding:24px">
        <h3>Vigie</h3><p>This link is not valid. Text <b>live</b> to get a fresh one.</p></body>
        """

    private static let page = """
        <!doctype html>
        <html lang="en"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
        <meta name="apple-mobile-web-app-capable" content="yes">
        <title>Vigie live</title>
        <style>
        :root{color-scheme:dark}
        *{box-sizing:border-box}
        body{margin:0;background:#0b0d10;color:#e6e8eb;font:15px -apple-system,system-ui,sans-serif}
        header{display:flex;align-items:center;justify-content:space-between;padding:14px 16px}
        .brand{font-weight:600;font-size:17px}
        .state{display:flex;align-items:center;gap:8px;font-size:13px;color:#aeb6bf}
        .dot{width:9px;height:9px;border-radius:50%;background:#5b636d}
        .dot.on{background:#e5484d}.dot.arming{background:#f5a524}
        .view{position:relative;background:#000;min-height:180px}
        .view img{display:block;width:100%;height:auto}
        .badge{position:absolute;top:10px;left:10px;font-size:11px;font-weight:700;letter-spacing:.8px;
          background:rgba(0,0,0,.6);padding:4px 8px;border-radius:4px;display:flex;align-items:center;gap:6px}
        .badge i{width:7px;height:7px;border-radius:50%;background:#e5484d;display:inline-block}
        .meta{padding:14px 16px 6px;font-size:13px;color:#9aa3ad;line-height:1.55;white-space:pre-line}
        .actions{display:flex;gap:10px;padding:10px 16px}
        button{flex:1;padding:13px;border-radius:10px;border:1px solid #2a2f36;background:#161a1f;color:#e6e8eb;
          font:inherit;font-weight:600}
        button.primary{background:#e6e8eb;color:#0b0d10;border-color:#e6e8eb}
        button:active{opacity:.7}
        .msg{padding:4px 16px 24px;font-size:13px;color:#9aa3ad;min-height:20px}
        </style></head><body>
        <header><div class="brand">Vigie</div>
        <div class="state"><span id="dot" class="dot"></span><span id="state">Connecting</span></div></header>
        <div class="view"><img id="cam" alt="Live camera"><div class="badge"><i></i>LIVE</div></div>
        <div class="meta" id="meta"></div>
        <div class="actions"><button id="arm" class="primary">Arm</button><button id="photo">Photo to iMessage</button></div>
        <div class="msg" id="msg"></div>
        <script>
        const k = new URLSearchParams(location.search).get('k') || '';
        const q = 'k=' + encodeURIComponent(k);
        const cam = document.getElementById('cam');
        function startStream() { if (!document.hidden) cam.src = '/stream?' + q + '&t=' + Date.now(); }
        cam.onerror = () => setTimeout(startStream, 2000);
        cam.onload = () => {};
        document.addEventListener('visibilitychange', () => {
          if (document.hidden) cam.removeAttribute('src'); else startStream();
        });
        setInterval(() => { if (!document.hidden && !cam.getAttribute('src')) startStream(); }, 5000);
        startStream();
        let armed = false;
        async function refresh() {
          try {
            const s = await (await fetch('/status?' + q, {cache: 'no-store'})).json();
            armed = s.armed;
            document.getElementById('state').textContent = s.state;
            document.getElementById('dot').className = 'dot ' + (s.armed ? (s.arming ? 'arming' : 'on') : '');
            document.getElementById('meta').textContent = s.summary;
            document.getElementById('arm').textContent = s.armed ? 'Disarm' : 'Arm';
          } catch (e) { document.getElementById('state').textContent = 'Offline'; }
        }
        refresh(); setInterval(refresh, 5000);
        async function act(action, text) {
          document.getElementById('msg').textContent = text;
          try { await fetch('/action?do=' + action + '&' + q, {cache: 'no-store'}); } catch (e) {}
          setTimeout(refresh, 700);
        }
        document.getElementById('arm').onclick = () =>
          act(armed ? 'disarm' : 'arm', armed ? 'Disarmed. Not watching.' : 'Armed. Watching now.');
        document.getElementById('photo').onclick = () => act('photo', 'Full-size photo on its way by iMessage.');
        </script></body></html>
        """
}
