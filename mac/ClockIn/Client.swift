import Foundation

struct Session: Codable { var access: String; var refresh: String; var expires: Date; var user: String }

struct ServerError: LocalizedError {
    let message: String; let status: Int
    var errorDescription: String? { message }
}

/// Talks to the shared database. The key is public by design: the database rules protect the data.
actor Client {
    static let base = "https://hjrfagjmmhcldhotnqxq.supabase.co"
    static let key = "sb_publishable_PV6Z75c6SUC_qXRcdqs7Ow_llmAFsR6"
    private let file: URL
    private(set) var session: Session?
    private var renewing: Task<String, Error>?

    init() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ClockIn")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("session.json") // Same place as the first version, so you stay logged in.
        if let data = try? Data(contentsOf: file) {
            if let s = try? JSONDecoder().decode(Session.self, from: data) { session = s }
            else if let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                    let a = o["access"] as? String, let r = o["refresh"] as? String, let u = o["user"] as? String {
                session = Session(access: a, refresh: r, expires: .distantPast, user: u)
            }
        }
    }

    private func keep(_ s: Session?) {
        session = s
        guard let s, let data = try? JSONEncoder().encode(s) else { try? FileManager.default.removeItem(at: file); return }
        try? data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    private func call(_ path: String, body: Data?, token: String?) async throws -> Data {
        var r = URLRequest(url: URL(string: Self.base + path)!, timeoutInterval: 15)
        r.setValue(Self.key, forHTTPHeaderField: "apikey")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.cachePolicy = .reloadIgnoringLocalCacheData
        if let token { r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body { r.httpMethod = "POST"; r.httpBody = body }
        let (data, response) = try await URLSession.shared.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            let text = ["msg", "error_description", "message", "error"].compactMap { o[$0] as? String }.first
            throw ServerError(message: text ?? "Something went wrong.", status: status)
        }
        return data
    }

    private func signedIn(_ data: Data) throws -> Session {
        struct Reply: Decodable { struct User: Decodable { let id: String }; let access_token: String; let refresh_token: String; let expires_in: Double; let user: User }
        let r = try JSONDecoder().decode(Reply.self, from: data)
        return Session(access: r.access_token, refresh: r.refresh_token, expires: Date().addingTimeInterval(r.expires_in), user: r.user.id)
    }

    func token() async throws -> String {
        guard let s = session else { throw ServerError(message: "Please log in again.", status: 401) }
        if s.expires.timeIntervalSinceNow > 60 { return s.access }
        if let renewing { return try await renewing.value }
        let t = Task { () throws -> String in
            do {
                let new = try signedIn(await call("/auth/v1/token?grant_type=refresh_token", body: Self.json(["refresh_token": s.refresh]), token: nil))
                keep(new)
                return new.access
            } catch let e as ServerError where [400, 401, 403].contains(e.status) {
                throw ServerError(message: "Please log in again.", status: 401)
            }
        }
        renewing = t
        defer { renewing = nil }
        return try await t.value
    }

    static func json(_ o: [String: Any]) -> Data { (try? JSONSerialization.data(withJSONObject: o)) ?? Data() }

    func get<T: Decodable & Sendable>(_ path: String, as: T.Type) async throws -> T {
        let data = try await call(path, body: nil, token: token())
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { c in
            let text = try c.singleValueContainer().decode(String.self)
            guard let date = Stamp.read(text) else { throw ServerError(message: "Unreadable time.", status: 0) }
            return date
        }
        return try d.decode(T.self, from: data)
    }
    @discardableResult
    func rpc(_ name: String, _ body: Data) async throws -> Data { try await call("/rest/v1/rpc/" + name, body: body, token: token()) }

    func logIn(email: String, password: String) async throws {
        keep(try signedIn(await call("/auth/v1/token?grant_type=password", body: Self.json(["email": email, "password": password]), token: nil)))
    }
    func signUp(email: String, password: String, name: String, code: String) async throws {
        _ = try await call("/functions/v1/signup", body: Self.json(["email": email, "password": password, "name": name, "code": code]), token: nil)
        try await logIn(email: email, password: password)
    }
    func logOut() async {
        let old = session?.access
        keep(nil)
        if let old { _ = try? await call("/auth/v1/logout?scope=local", body: Self.json([:]), token: old) }
    }

    func save(id: String?, start: Date, end: Date?) async throws -> String? {
        let data = try await rpc("save_shift", Self.json(["p_id": id as Any? ?? NSNull(), "p_started_at": Stamp.write(start), "p_ended_at": end.map(Stamp.write) as Any? ?? NSNull()]))
        return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["id"] as? String
    }
    /// True if the shift was still running.
    func end(_ e: PowerGuard.End) async throws -> Bool {
        let data = try await rpc("end_shift", Self.json(["p_id": e.shift, "p_ended_at": Stamp.write(e.at)]))
        return String(decoding: data, as: UTF8.self).contains("true")
    }
}

/// Tells the app the moment someone clocks in or out. The app also checks every 20 seconds, in case this is blocked.
final class Live {
    private let client: Client
    private var loop: Task<Void, Never>?
    init(_ client: Client) { self.client = client }
    func stop() { loop?.cancel(); loop = nil }
    func start(_ changed: @escaping @Sendable () async -> Void) {
        stop()
        let client = client
        loop = Task.detached {
            while !Task.isCancelled {
                if let t = try? await client.token() { await Self.listen(client, t, changed) }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
    private static func listen(_ client: Client, _ token: String, _ changed: @escaping @Sendable () async -> Void) async {
        let url = URL(string: Client.base.replacingOccurrences(of: "https", with: "wss") + "/realtime/v1/websocket?apikey=\(Client.key)&vsn=1.0.0")!
        let socket = URLSession.shared.webSocketTask(with: url)
        socket.resume()
        @Sendable func send(_ topic: String, _ event: String, _ payload: [String: Any]) async throws {
            let data = Client.json(["topic": topic, "event": event, "payload": payload, "ref": "1", "join_ref": "1"])
            try await socket.send(.string(String(decoding: data, as: UTF8.self)))
        }
        let beat = Task {
            var sent = token
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(25))
                try await send("phoenix", "heartbeat", [:])
                if let t = try? await client.token(), t != sent { sent = t; try await send("realtime:team", "access_token", ["access_token": t]) }
            }
        }
        defer { beat.cancel(); socket.cancel() }
        await withTaskCancellationHandler {
            do {
                let changes = ["shifts", "profiles"].map { ["event": "*", "schema": "public", "table": $0] }
                try await send("realtime:team", "phx_join", ["access_token": token, "config": ["postgres_changes": changes]])
                while !Task.isCancelled {
                    guard case .string(let text) = try await socket.receive(),
                          let o = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], let event = o["event"] as? String else { continue }
                    if event == "postgres_changes" { await changed() }
                    if (event == "phx_error" || event == "phx_close"), o["topic"] as? String == "realtime:team" { return }
                }
            } catch {}
        } onCancel: { socket.cancel() }
    }
}
