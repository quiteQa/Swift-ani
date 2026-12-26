import AniData
import Foundation

/// Validation and sanitization rules matching `DanmakuSanitizer` and `DanmakuSendValidation`.
public enum DanmakuValidation {
    public static let minCodePoints = 1
    public static let maxCodePoints = 100

    public static func sanitize(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    public static func isValidForSend(_ text: String) -> Bool {
        let count = sanitize(text).unicodeScalars.count
        return count >= minCodePoints && count <= maxCodePoints
    }
}

/// Active placed danmaku ready for frame-rate rendering.
public struct ActiveDanmaku: Identifiable, Equatable, Sendable {
    public let id: String
    public let item: DanmakuItem
    public let trackIndex: Int
    public let placedAtPlayTimeMs: Int64
    public let estimatedWidth: Double
    public let speedPointsPerSecond: Double
    public let durationMs: Int64

    public init(
        item: DanmakuItem,
        trackIndex: Int,
        placedAtPlayTimeMs: Int64,
        estimatedWidth: Double,
        speedPointsPerSecond: Double,
        durationMs: Int64
    ) {
        self.id = "\(item.id)@\(placedAtPlayTimeMs)"
        self.item = item
        self.trackIndex = trackIndex
        self.placedAtPlayTimeMs = placedAtPlayTimeMs
        self.estimatedWidth = estimatedWidth
        self.speedPointsPerSecond = speedPointsPerSecond
        self.durationMs = durationMs
    }

    /// Current leading X position in viewport coordinates for floating danmaku.
    public func xPosition(atPlayTimeMs currentMs: Int64, viewportWidth: Double) -> Double {
        let elapsedSeconds = Double(currentMs - placedAtPlayTimeMs) / 1000.0
        return viewportWidth - elapsedSeconds * speedPointsPerSecond
    }

    public func isExpired(atPlayTimeMs currentMs: Int64, viewportWidth: Double) -> Bool {
        switch item.location {
        case .normal:
            let rightEdge = xPosition(atPlayTimeMs: currentMs, viewportWidth: viewportWidth) + estimatedWidth
            return rightEdge < -8
        case .top, .bottom:
            return currentMs - placedAtPlayTimeMs >= durationMs
        }
    }
}

/// Collision-avoiding danmaku track layout engine matching `FloatingDanmakuTrack` & `FixedDanmakuTrack`.
public final class DanmakuLayoutEngine: @unchecked Sendable {
    public var config: DanmakuSettings
    public var timeShiftMillis: Int64 = 0
    public var compiledRegexFilters: [NSRegularExpression] = []

    private var timeline: [DanmakuItem] = []
    private var nextCursor: Int = 0
    private var lastTickPlayTimeMs: Int64 = 0

    public private(set) var activeFloating: [ActiveDanmaku] = []
    public private(set) var activeTop: [ActiveDanmaku] = []
    public private(set) var activeBottom: [ActiveDanmaku] = []

    public init(config: DanmakuSettings = DanmakuSettings()) {
        self.config = config
    }

    public func updateRegexFilters(_ filters: [DanmakuRegexFilter]) {
        compiledRegexFilters = filters
            .filter(\.enabled)
            .compactMap { try? NSRegularExpression(pattern: $0.regex, options: []) }
    }

    /// Replaces the danmaku timeline seamlessly (preserving already-scrolling items during pool upgrade).
    public func setTimeline(_ items: [DanmakuItem], currentPlayTimeMs: Int64, preserveActive: Bool = true) {
        timeline = items.sorted { $0.playTimeMilliseconds < $1.playTimeMilliseconds }
        if !preserveActive {
            clearActive()
        }
        let adjusted = currentPlayTimeMs - timeShiftMillis
        nextCursor = binarySearchFirstIndex(atOrAfter: adjusted)
        lastTickPlayTimeMs = currentPlayTimeMs
    }

    public func clearActive() {
        activeFloating.removeAll()
        activeTop.removeAll()
        activeBottom.removeAll()
    }

    /// Handles player seek by clearing active tracks and repopulating a 2-second lookback window.
    public func seek(toPlayTimeMs playTimeMs: Int64, viewportSize: CGSize) {
        clearActive()
        let lookbackStart = max(0, playTimeMs - timeShiftMillis - 2_000)
        nextCursor = binarySearchFirstIndex(atOrAfter: lookbackStart)
        lastTickPlayTimeMs = playTimeMs
        tick(playTimeMs: playTimeMs, viewportSize: viewportSize)
    }

    /// Inserts an immediately visible danmaku (e.g. just sent by the local user).
    public func insertImmediate(_ item: DanmakuItem, atPlayTimeMs playTimeMs: Int64, viewportSize: CGSize) {
        place(item: item, currentPlayTimeMs: playTimeMs, viewportSize: viewportSize)
    }

    /// Advances active tracks and spawns newly due danmaku items.
    public func tick(playTimeMs: Int64, viewportSize: CGSize) {
        guard config.enabled, viewportSize.width > 0, viewportSize.height > 0 else { return }

        // Detect backward jump or large forward jump (> 3s) as an implicit seek.
        if playTimeMs < lastTickPlayTimeMs - 500 || playTimeMs > lastTickPlayTimeMs + 3_000 {
            lastTickPlayTimeMs = playTimeMs
            clearActive()
            nextCursor = binarySearchFirstIndex(atOrAfter: max(0, playTimeMs - timeShiftMillis - 1_500))
        } else {
            lastTickPlayTimeMs = playTimeMs
        }

        let width = Double(viewportSize.width)
        activeFloating.removeAll { $0.isExpired(atPlayTimeMs: playTimeMs, viewportWidth: width) }
        activeTop.removeAll { $0.isExpired(atPlayTimeMs: playTimeMs, viewportWidth: width) }
        activeBottom.removeAll { $0.isExpired(atPlayTimeMs: playTimeMs, viewportWidth: width) }

        let targetSourceTime = playTimeMs - timeShiftMillis
        while nextCursor < timeline.count {
            let candidate = timeline[nextCursor]
            if candidate.playTimeMilliseconds > targetSourceTime {
                break
            }
            nextCursor += 1
            // Skip stale items older than 4 seconds when catching up.
            if targetSourceTime - candidate.playTimeMilliseconds > 4_000 {
                continue
            }
            if isFilteredOut(candidate) {
                continue
            }
            place(item: candidate, currentPlayTimeMs: playTimeMs, viewportSize: viewportSize)
        }
    }

    /// Checks whether placing `next` behind `prev` on the same floating lane will collide before exiting.
    public static func willClash(
        prevRightEdge: Double,
        prevSpeed: Double,
        nextLeftEdge: Double,
        nextSpeed: Double,
        safeSeparation: Double
    ) -> Bool {
        if prevRightEdge + safeSeparation > nextLeftEdge {
            return true
        }
        guard nextSpeed > prevSpeed, prevSpeed > 0 else { return false }
        let prevExitTime = max(0, prevRightEdge) / prevSpeed
        let nextReachLeftTime = max(0, nextLeftEdge - safeSeparation) / nextSpeed
        return nextReachLeftTime < prevExitTime
    }

    public static func convertText(_ text: String, mode: DanmakuTextConversionMode) -> String {
        switch mode {
        case .original:
            return text
        case .simplified:
            return text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
        case .traditional:
            return text.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? text
        case .taiwan:
            let base = text.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? text
            return applyRegionalVariants(base, replacements: [
                ("裡", "裡"), ("裏", "裡"), ("著", "著"), ("爲", "為"), ("線", "線"), ("綫", "線"),
                ("軟件", "軟體"), ("視頻", "影片"), ("網絡", "網路"), ("彈幕", "彈幕"),
            ])
        case .hongKong:
            let base = text.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? text
            return applyRegionalVariants(base, replacements: [
                ("裡", "裏"), ("為", "為"), ("軟體", "軟件"), ("網路", "網絡"), ("影片", "影片"),
            ])
        }
    }

    private static func applyRegionalVariants(_ text: String, replacements: [(String, String)]) -> String {
        var result = text
        for (source, target) in replacements where source != target {
            result = result.replacingOccurrences(of: source, with: target)
        }
        return result
    }

    private func place(item rawItem: DanmakuItem, currentPlayTimeMs: Int64, viewportSize: CGSize) {
        let convertedText = Self.convertText(rawItem.text, mode: config.textConversion)
        let item = convertedText == rawItem.text
            ? rawItem
            : DanmakuItem(
                id: rawItem.id,
                playTimeMilliseconds: rawItem.playTimeMilliseconds,
                colorRGB: rawItem.colorRGB,
                text: convertedText,
                location: rawItem.location
            )
        let trackHeight = Double(config.fontSize) * 1.38
        let usableHeight = Double(viewportSize.height) * Double(max(0.1, min(config.displayAreaFraction, 1.0)))
        let maxTracks = max(1, Int(usableHeight / trackHeight))
        let width = Double(viewportSize.width)
        let estWidth = estimateTextWidth(item.text, fontSize: Double(config.fontSize))

        switch item.location {
        case .normal:
            guard config.enableFloating else { return }
            let baseWidth = 140.0
            let lengthFactor = max(1.0, pow(1.12, max(0.0, log2(max(estWidth, 1.0) / baseWidth))))
            let speed = Double(config.speedPointsPerSecond) * lengthFactor

            for track in 0..<maxTracks {
                let lastInTrack = activeFloating
                    .filter { $0.trackIndex == track }
                    .max { $0.placedAtPlayTimeMs < $1.placedAtPlayTimeMs }

                if let prev = lastInTrack {
                    let prevRight = prev.xPosition(atPlayTimeMs: currentPlayTimeMs, viewportWidth: width) + prev.estimatedWidth
                    if Self.willClash(
                        prevRightEdge: prevRight,
                        prevSpeed: prev.speedPointsPerSecond,
                        nextLeftEdge: width,
                        nextSpeed: speed,
                        safeSeparation: Double(config.safeSeparation)
                    ) {
                        continue
                    }
                }

                activeFloating.append(ActiveDanmaku(
                    item: item,
                    trackIndex: track,
                    placedAtPlayTimeMs: currentPlayTimeMs,
                    estimatedWidth: estWidth,
                    speedPointsPerSecond: speed,
                    durationMs: Int64(((width + estWidth) / max(speed, 1)) * 1000)
                ))
                return
            }

        case .top:
            guard config.enableTop else { return }
            let occupied = Set(activeTop.map(\.trackIndex))
            for track in 0..<maxTracks where !occupied.contains(track) {
                activeTop.append(ActiveDanmaku(
                    item: item,
                    trackIndex: track,
                    placedAtPlayTimeMs: currentPlayTimeMs,
                    estimatedWidth: estWidth,
                    speedPointsPerSecond: 0,
                    durationMs: 4_500
                ))
                return
            }

        case .bottom:
            guard config.enableBottom else { return }
            let occupied = Set(activeBottom.map(\.trackIndex))
            for track in 0..<maxTracks where !occupied.contains(track) {
                activeBottom.append(ActiveDanmaku(
                    item: item,
                    trackIndex: track,
                    placedAtPlayTimeMs: currentPlayTimeMs,
                    estimatedWidth: estWidth,
                    speedPointsPerSecond: 0,
                    durationMs: 4_500
                ))
                return
            }
        }
    }

    private func isFilteredOut(_ item: DanmakuItem) -> Bool {
        guard config.enableRegexFilter, !compiledRegexFilters.isEmpty else { return false }
        let nsRange = NSRange(item.text.startIndex..<item.text.endIndex, in: item.text)
        return compiledRegexFilters.contains { $0.firstMatch(in: item.text, range: nsRange) != nil }
    }

    private func estimateTextWidth(_ text: String, fontSize: Double) -> Double {
        var units = 0.0
        for scalar in text.unicodeScalars {
            units += scalar.value > 0x7F ? 1.0 : 0.56
        }
        return max(fontSize, units * fontSize)
    }

    private func binarySearchFirstIndex(atOrAfter targetMs: Int64) -> Int {
        var low = 0
        var high = timeline.count
        while low < high {
            let mid = (low + high) / 2
            if timeline[mid].playTimeMilliseconds < targetMs {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }
}
