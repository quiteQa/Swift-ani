import Foundation

/// Polymorphic playback history sync operation discriminated by `"opType"`.
public enum AniPlaybackHistoryOp: Codable, Equatable, Hashable, Sendable {
    case upsert(AniUPSERT)
    case delete(AniDELETE)

    private enum DiscriminatorKey: String, CodingKey {
        case opType
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: DiscriminatorKey.self)
        let opType = try container.decode(String.self, forKey: .opType)
        switch opType {
        case "UPSERT":
            self = .upsert(try AniUPSERT(from: decoder))
        case "DELETE":
            self = .delete(try AniDELETE(from: decoder))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .opType,
                in: container,
                debugDescription: "Unknown AniPlaybackHistoryOp opType: \(opType)"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: DiscriminatorKey.self)
        switch self {
        case .upsert(let payload):
            try container.encode("UPSERT", forKey: .opType)
            try payload.encode(to: encoder)
        case .delete(let payload):
            try container.encode("DELETE", forKey: .opType)
            try payload.encode(to: encoder)
        }
    }
}
