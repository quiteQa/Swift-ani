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

/// Manages synchronized Watch Together rooms over Animeko's REST + SSE protocol.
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
    private var sseTask: Task<Void, Never>?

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
        startSSELoop(roomID: response.roomId, nonce: response.sessionNonce)
    }

    public func reportState(
        memberState: AniWatchTogetherMemberState,
        watching: AniWatchTogetherWatchingInfo?
    ) async {
        guard let roomID = snapshot?.roomId, let nonce = sessionNonce else { return }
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
        sseTask?.cancel()
        sseTask = nil
        if let roomID = snapshot?.roomId, let nonce = sessionNonce {
            _ = try? await api.leaveWatchTogetherRoom(
                roomId: roomID,
                aniLeaveWatchTogetherRoomRequest: AniLeaveWatchTogetherRoomRequest(sessionNonce: nonce)
            )
        }
        snapshot = nil
        sessionNonce = nil
        isHost = false
        connectionState = .disconnected
    }

    private func startSSELoop(roomID: String, nonce: String) {
        sseTask?.cancel()
        sseTask = Task { [weak self] in
            guard let self else { return }
            self.connectionState = .connectedSSE
            let request = AniHTTPRequest(
                method: .get,
                pathOrURL: "/v2/watch-together/rooms/\(roomID)/events",
                queryItems: [URLQueryItem(name: "sessionNonce", value: nonce)],
                requiresAuth: true,
                useAniServerFailover: true
            )
            let stream = await httpClient.streamSSE(request)
            do {
                for try await event in stream {
                    if Task.isCancelled { break }
                    self.handleSSEEvent(event)
                }
            } catch {
                if !Task.isCancelled {
                    self.connectionState = .degradedPolling
                    self.lastError = error.localizedDescription
                }
            }
        }
    }

    private func handleSSEEvent(_ event: ServerSentEvent) {
        switch event.event?.lowercased() {
        case "snapshot":
            if let data = event.data.data(using: .utf8),
               let decoded = try? JSONDecoder.aniDefault.decode(AniWatchTogetherRoomSnapshot.self, from: data) {
                snapshot = decoded
                updateClockOffset(serverTimeMillis: decoded.serverTime)
            }
        case "bye":
            snapshot = nil
            sessionNonce = nil
            connectionState = .disconnected
        default:
            break
        }
    }

    private func updateClockOffset(serverTimeMillis: Int64) {
        let localMillis = Int64(Date().timeIntervalSince1970 * 1000)
        serverClockOffsetMillis = serverTimeMillis - localMillis
    }
}
