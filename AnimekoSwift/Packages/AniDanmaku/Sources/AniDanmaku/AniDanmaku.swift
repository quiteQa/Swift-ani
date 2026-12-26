import AniAPI
import AniCore
import AniData
import Foundation

/// Danmaku display lane types.
public enum DanmakuLocation: String, Codable, Sendable {
    case normal
    case top
    case bottom
}

/// Core danmaku item representation.
public struct DanmakuItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let playTimeMilliseconds: Int64
    public let colorRGB: UInt32
    public let text: String
    public let location: DanmakuLocation

    public init(
        id: String,
        playTimeMilliseconds: Int64,
        colorRGB: UInt32,
        text: String,
        location: DanmakuLocation
    ) {
        self.id = id
        self.playTimeMilliseconds = playTimeMilliseconds
        self.colorRGB = colorRGB
        self.text = text
        self.location = location
    }
}
