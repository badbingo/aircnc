import Foundation

protocol MessagesRealtimeServicing: AnyObject {
    func subscribe(
        tenancyID: String,
        tokenProvider: @escaping () async throws -> String,
        onChange: @escaping @MainActor () -> Void
    )
    func unsubscribe()
}

/// Minimal Supabase Realtime Phoenix client for the private INSERT-only
/// messages channel. Payloads are treated as a refresh signal; message bodies
/// and attachment paths always come from the authorized RPC/Storage APIs.
final class SupabaseMessagesRealtime: MessagesRealtimeServicing {
    private let config: PublicSupabaseConfig
    private let session: URLSession
    private let queue = DispatchQueue(label: "com.jnostudio.aircnc.messages-realtime")
    private var generation = UUID()
    private var socket: URLSessionWebSocketTask?
    private var heartbeatTask: Task<Void, Never>?
    private var receiveTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?

    init(config: PublicSupabaseConfig, session: URLSession = .shared) {
        self.config = config
        self.session = session
    }

    func subscribe(
        tenancyID: String,
        tokenProvider: @escaping () async throws -> String,
        onChange: @escaping @MainActor () -> Void
    ) {
        unsubscribe()
        let tokenSource = tokenProvider
        let generation = generation
        reconnectTask = Task { [weak self] in
            var attempt = 0
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    let token = try await tokenSource()
                    try Task.checkCancellation()
                    try await self.connectAndReceive(
                        tenancyID: tenancyID,
                        token: token,
                        generation: generation,
                        onChange: onChange
                    )
                } catch is CancellationError {
                    return
                } catch {
                    // Realtime is an enhancement. RPC refresh remains the
                    // source of truth when the socket is unavailable.
                }
                attempt += 1
                let delay = min(15.0, Double(1 << min(attempt, 4)))
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }
    }

    func unsubscribe() {
        generation = UUID()
        heartbeatTask?.cancel()
        receiveTask?.cancel()
        reconnectTask?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        heartbeatTask = nil
        receiveTask = nil
        reconnectTask = nil
    }

    private func connectAndReceive(
        tenancyID: String,
        token: String,
        generation: UUID,
        onChange: @escaping @MainActor () -> Void
    ) async throws {
        guard var components = URLComponents(url: config.url, resolvingAgainstBaseURL: false) else {
            throw AircncError(.configuration)
        }
        let basePath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.path = "/" + ([basePath, "realtime", "v1", "websocket"].filter { !$0.isEmpty }.joined(separator: "/"))
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        components.queryItems = [
            URLQueryItem(name: "apikey", value: config.anonKey),
            URLQueryItem(name: "vsn", value: "1.0.0")
        ]
        guard let url = components.url else { throw AircncError(.configuration) }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let task = session.webSocketTask(with: request)
        socket = task
        task.resume()
        defer {
            heartbeatTask?.cancel()
            heartbeatTask = nil
            if socket === task {
                task.cancel(with: .goingAway, reason: nil)
                socket = nil
            }
        }

        let topic = "realtime:messages:\(tenancyID)"
        let filter: [String: Any] = [
            "event": "INSERT",
            "schema": "public",
            "table": "messages",
            "filter": "tenancy_id=eq.\(tenancyID)"
        ]
        let payload: [String: Any] = [
            "config": [
                "broadcast": ["ack": false, "self": false],
                "presence": ["key": "", "enabled": false],
                "private": true,
                "postgres_changes": [filter]
            ],
            "access_token": token
        ]
        try await send([
            "topic": topic,
            "event": "phx_join",
            "payload": payload,
            "ref": "1"
        ], on: task)

        heartbeatTask = Task { [weak self] in
            var ref = 2
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 25_000_000_000)
                guard !Task.isCancelled else { return }
                try? await self?.send([
                    "topic": "phoenix",
                    "event": "heartbeat",
                    "payload": [:],
                    "ref": "\(ref)"
                ], on: task)
                ref += 1
            }
        }

        while !Task.isCancelled {
            let message = try await task.receive()
            let data: Data
            switch message {
            case let .data(value): data = value
            case let .string(value): data = Data(value.utf8)
            @unknown default: continue
            }
            guard let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (event["event"] as? String) == "postgres_changes",
                  (event["topic"] as? String) == topic else { continue }
            await MainActor.run(body: onChange)
        }
    }

    private func send(_ value: [String: Any], on task: URLSessionWebSocketTask) async throws {
        let data = try JSONSerialization.data(withJSONObject: value)
        guard let text = String(data: data, encoding: .utf8) else { return }
        try await task.send(.string(text))
    }
}
