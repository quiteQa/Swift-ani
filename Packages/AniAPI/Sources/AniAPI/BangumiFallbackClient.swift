import AniCore
import Foundation

/// Minimal direct Bangumi API v0 client for the single endpoint not proxied by Animeko server:
/// resolving a Bangumi `subject_id` from an `episodeId` (e.g. `ani://episodes/{episodeId}` deep links).
public struct BangumiFallbackClient: Sendable {
    private struct EpisodeDTO: Decodable {
        let subject_id: Int
    }

    private let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func resolveSubjectID(forEpisodeID episodeID: Int) async throws -> Int {
        let url = "\(AniAPIConfiguration.bangumiBaseURL.absoluteString)/v0/episodes/\(episodeID)"
        let dto: EpisodeDTO = try await client.sendJSON(
            AniHTTPRequest(
                method: .get,
                pathOrURL: url,
                headers: ["Accept": "application/json"],
                requiresAuth: false,
                useAniServerFailover: false,
                attachInstallID: false
            )
        )
        return dto.subject_id
    }
}
