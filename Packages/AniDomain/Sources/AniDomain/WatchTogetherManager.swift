import AniAPI
import AniCore
import Foundation

/// Connection state of a Watch Together session.
public enum WatchTogetherConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case connectedSSE
    case degradedPolling
}

/// Manages synchronized Watch Together rooms over Animeko's REST + SSE protocol
/// with automatic degraded HTTP polling fallback and periodic SSE recovery.
@MainActor
@Observable
public final class WatchTogetherManager {
    public private(set) var connectionState: WatchTogetherConnectionState = .disconnected
    public private(set) var snapshot: AniWatchTogetherRoomSnapshot?
    public private(set) var isHost: Bool = false
    public var isFollowing: Bool = true
    public private(set) var serverClockOffsetMillis: Int64 = 0
    public private(set) var lastError: String?

    private let httpClient: AniHTTPClient
    private let api: WatchTogetherAniAPI
    private var sessionNonce: String?
    private var lastReportedState: AniWatchTogetherMemberState = .idle
    private var lastReportedWatching: AniWatchTogetherWatchingInfo?
    private var connectionTask: Task<Void, Never>?

    public init(httpClient: AniHTTPClient, api: WatchTogetherAniAPI) {
        self.httpClient = httpClient
        self.api = api
    }

    public var isInRoom: Bool {
        snapshot != nil
    }

    public func joinRoom(name: String, password: String) async throws {
        connectionState = .connecting
        lastError = nil
        let response = try await api.joinWatchTogetherRoom(
            aniJoinWatchTogetherRoomRequest: AniJoinWatchTogetherRoomRequest(
                roomName: name,
                password: password,
                following: isFollowing
            )
        )
        sessionNonce = response.sessionNonce
        isHost = response.isHost
        snapshot = response.snapshot
        updateClockOffset(serverTimeMillis: response.serverTime)
        startConnectionLoop(roomID: response.roomId, nonce: response.sessionNonce)
    }

    public func reportState(
        memberState: AniWatchTogetherMemberState,
        watching: AniWatchTogetherWatchingInfo?
    ) async {
        guard let roomID = snapshot?.roomId, let nonce = sessionNonce else { return }
        lastReportedState = memberState
        lastReportedWatching = watching
        do {
            let response = try await api.reportWatchTogetherState(
                roomId: roomID,
                aniReportWatchTogetherStateRequest: AniReportWatchTogetherStateRequest(
                    sessionNonce: nonce,
                    memberState: memberState,
                    following: isFollowing,
                    watching: watching,
                    knownVersion: snapshot?.version
                )
            )
            if let updated = response.snapshot {
                snapshot = updated
            }
            updateClockOffset(serverTimeMillis: response.serverTime)
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func leaveRoom() async {
        connectionTask?.cancel()
        connectionTask = nil
        if let roomID = snapshot?.roomId, let nonce = sessionNonce {
            _ = try? await api.leaveWatchTogetherRoom(
                roomId: roomID,
                aniLeaveWatchTogetherRoomRequest: AniLeaveWatchTogetherRoomRequest(sessionNonce: nonce)
            )
        }
        snapshot = nil
        sessionNonce = nil
        lastReportedWatching = nil
        lastReportedState = .idle
        isHost = false
        connectionState = .disconnected
    }

    private func startConnectionLoop(roomID: String, nonce: String) {
        connectionTask?.cancel()
        connectionTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled && self.sessionNonce == nonce {
                self.connectionState = .connectedSSE
                let request = AniHTTPRequest(
                    method: .get,
                    pathOrURL: "/v2/watch-together/rooms/\(roomID)/events",
                    queryItems: [URLQueryItem(name: "sessionNonce", value: nonce)],
                    requiresAuth: true,
                    useAniServerFailover: true
                )
                let stream = await httpClient.streamSSE(request)
                var receivedBye = false
                do {
                    for try await event in stream {
                        if Task.isCancelled || self.sessionNonce != nonce { return }
                        if self.handleSSEEvent(event) {
                            receivedBye = true
                            break
                        }
                    }
                } catch {
                    if Task.isCancelled || self.sessionNonce != nonce { return }
                    self.lastError = error.localizedDescription
                }

                if receivedBye || Task.isCancelled || self.sessionNonce != nonce {
                    return
                }

                // Fall back to 3-second REST polling for 10 cycles (~30s), then retry SSE.
                self.connectionState = .degradedPolling
                for _ in 0..<10 {
                    try? await Task.sleep(for: .seconds(3))
                    guard !Task.isCancelled, self.sessionNonce == nonce else { return }
                    await self.reportState(
                        memberState: self.lastReportedState,
                        watching: self.isHost ? self.lastReportedWatching : nil
                    )
                }
            }
        }
    }

    /// Returns `true` when the server ended the session (`bye`).
    private func handleSSEEvent(_ event: ServerSentEvent) -> Bool {
        switch event.event?.lowercased() {
        case "snapshot":
            if let data = event.data.data(using: .utf8),
               let decoded = try? JSONDecoder.aniDefault.decode(AniWatchTogetherRoomSnapshot.self, from: data) {
                snapshot = decoded
                updateClockOffset(serverTimeMillis: decoded.serverTime)
            }
            return false
        case "bye":
            snapshot = nil
            sessionNonce = nil
            connectionState = .disconnected
            return true
        default:
            return false
        }
    }

    private func updateClockOffset(serverTimeMillis: Int64) {
        let localMillis = Int64(Date().timeIntervalSince1970 * 1000)
        serverClockOffsetMillis = serverTimeMillis - localMillis
    }
}
