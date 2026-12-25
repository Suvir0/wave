import Foundation
import Network

/// Shows the current song on Discord through the Discord app on this Mac. Nothing goes over the internet from here.
public actor DiscordPresence {
    public enum Status: Sendable, Equatable { case off, connecting, connected(String), notRunning, wrongID, failed(String) }
    private struct Ended: Error {}
    private let paths: [String], gap: Duration, onStatus: @Sendable (Status) -> Void
    private var id = "", session: Task<Void, Never>?, link: NWConnection?, isReady = false
    private var wanted: DiscordActivity?, sent: DiscordActivity??, sending: Task<Void, Never>?, lastSend: ContinuousClock.Instant?

    /// Discord allows about five updates in 20 seconds, so they're spaced out by `gap`.
    public init(paths: [String]? = nil, gap: Duration = .seconds(4), onStatus: @escaping @Sendable (Status) -> Void) {
        self.paths = paths ?? (0..<10).map { NSTemporaryDirectory() + "discord-ipc-\($0)" }
        self.gap = gap; self.onStatus = onStatus
    }
    public static func isValid(id: String) -> Bool { (17...20).contains(id.count) && id.allSatisfy { $0.isASCII && $0.isNumber } }

    /// Connects with a Discord application ID, or disconnects with nil.
    public func use(_ new: String?) {
        let new = new ?? ""
        guard new != id else { return }
        id = new; session?.cancel(); session = nil; drop()
        guard !new.isEmpty else { return onStatus(.off) }
        guard Self.isValid(id: new) else { return onStatus(.wrongID) }
        session = Task { await run(new) }
    }
    public func show(_ a: DiscordActivity?) { wanted = a; flush() }

    private func drop() { link?.cancel(); link = nil; isReady = false; sent = nil; sending?.cancel(); sending = nil }

    private func run(_ id: String) async {
        onStatus(.connecting)
        while !Task.isCancelled {
            do {
                guard let c = await connect() else { onStatus(.notRunning); try await Task.sleep(for: .seconds(15)); continue }
                guard !Task.isCancelled else { return c.cancel() }
                link = c
                try await send(.handshake, ["v": 1, "client_id": id], on: c)
                while true {
                    guard let h = DiscordFrame.header(try await read(8, from: c)) else { throw Ended() }
                    let body = h.length > 0 ? try await read(h.length, from: c) : Data()
                    let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
                    guard !Task.isCancelled, link === c else { return }
                    switch h.kind {
                    case .ping: try await write(DiscordFrame.encode(.pong, body), on: c)
                    case .close:
                        if json?["code"] as? Int == 4000 { drop(); return onStatus(.wrongID) }
                        throw Ended()
                    case .frame:
                        let data = json?["data"] as? [String: Any]
                        if json?["evt"] as? String == "READY" {
                            let user = data?["user"] as? [String: Any]
                            isReady = true; onStatus(.connected(user?["global_name"] as? String ?? user?["username"] as? String ?? "")); flush()
                        } else if json?["evt"] as? String == "ERROR" { onStatus(.failed(data?["message"] as? String ?? "Discord didn't accept the update.")) }
                    default: break
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                drop(); onStatus(.notRunning)
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }
    /// Sends the newest activity, waiting if one went out just now.
    private func flush() {
        guard isReady, sending == nil, sent != .some(wanted) else { return }
        sending = Task {
            if let lastSend { try? await Task.sleep(until: lastSend + gap) }
            guard !Task.isCancelled, let link else { return }
            let now = wanted; sent = .some(now); lastSend = .now
            var args: [String: Any] = ["pid": Int(ProcessInfo.processInfo.processIdentifier)]
            if let now, let d = try? JSONEncoder().encode(now) { args["activity"] = try? JSONSerialization.jsonObject(with: d) }
            try? await send(.frame, ["cmd": "SET_ACTIVITY", "args": args, "nonce": UUID().uuidString], on: link)
            guard !Task.isCancelled else { return }
            sending = nil; flush()
        }
    }

    // MARK: Socket
    private func connect() async -> NWConnection? {
        for p in paths where FileManager.default.fileExists(atPath: p) {
            let c = NWConnection(to: .unix(path: p), using: .tcp)
            let ok = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
                nonisolated(unsafe) var waiting = true // Only touched on the connection's own serial queue.
                @Sendable func finish(_ v: Bool) { if waiting { waiting = false; done.resume(returning: v) } }
                c.stateUpdateHandler = { s in switch s { case .ready: finish(true); case .waiting, .failed, .cancelled: finish(false); default: break } }
                c.start(queue: DispatchQueue(label: "wave.discord"))
            }
            if ok { return c }
            c.cancel()
        }
        return nil
    }
    private func send(_ kind: DiscordFrame.Kind, _ json: [String: Any], on c: NWConnection) async throws {
        try await write(DiscordFrame.encode(kind, JSONSerialization.data(withJSONObject: json)), on: c)
    }
    private func write(_ d: Data, on c: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            c.send(content: d, completion: .contentProcessed { e in if let e { done.resume(throwing: e) } else { done.resume() } })
        }
    }
    private func read(_ n: Int, from c: NWConnection) async throws -> Data {
        try await withCheckedThrowingContinuation { done in
            c.receive(minimumIncompleteLength: n, maximumLength: n) { d, _, _, e in
                if let d, d.count == n { done.resume(returning: d) } else { done.resume(throwing: e ?? Ended()) }
            }
        }
    }
}
