import AniData
import SwiftUI

/// High-frame-rate (up to 120Hz ProMotion) SwiftUI `Canvas` danmaku renderer.
public struct DanmakuCanvasView: View {
    public let engine: DanmakuLayoutEngine
    public let playTimeProvider: @MainActor () -> Int64
    public let isPlaying: Bool

    public init(
        engine: DanmakuLayoutEngine,
        isPlaying: Bool,
        playTimeProvider: @escaping @MainActor () -> Int64
    ) {
        self.engine = engine
        self.isPlaying = isPlaying
        self.playTimeProvider = playTimeProvider
    }

    public var body: some View {
        TimelineView(.animation(paused: !isPlaying)) { _ in
            Canvas { context, size in
                guard engine.config.enabled, size.width > 0, size.height > 0 else { return }
                let nowMs = playTimeProvider()
                engine.tick(playTimeMs: nowMs, viewportSize: size)

                let fontSize = CGFloat(engine.config.fontSize)
                let lineHeight = fontSize * 1.38
                let alpha = Double(engine.config.alpha)
                let allowColor = engine.config.enableColor
                let font = Font.system(size: fontSize, weight: .semibold)

                for item in engine.activeFloating {
                    let x = item.xPosition(atPlayTimeMs: nowMs, viewportWidth: Double(size.width))
                    let y = CGFloat(item.trackIndex) * lineHeight + 6
                    drawDanmaku(
                        text: item.item.text,
                        colorRGB: allowColor ? item.item.colorRGB : 0xFFFFFF,
                        at: CGPoint(x: x, y: y),
                        anchor: .topLeading,
                        font: font,
                        alpha: alpha,
                        in: &context
                    )
                }

                for item in engine.activeTop {
                    let y = CGFloat(item.trackIndex) * lineHeight + 6
                    drawDanmaku(
                        text: item.item.text,
                        colorRGB: allowColor ? item.item.colorRGB : 0xFFFFFF,
                        at: CGPoint(x: size.width / 2, y: y),
                        anchor: .top,
                        font: font,
                        alpha: alpha,
                        in: &context
                    )
                }

                for item in engine.activeBottom {
                    let y = size.height - CGFloat(item.trackIndex + 1) * lineHeight - 8
                    drawDanmaku(
                        text: item.item.text,
                        colorRGB: allowColor ? item.item.colorRGB : 0xFFFFFF,
                        at: CGPoint(x: size.width / 2, y: y),
                        anchor: .top,
                        font: font,
                        alpha: alpha,
                        in: &context
                    )
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func drawDanmaku(
        text: String,
        colorRGB: UInt32,
        at point: CGPoint,
        anchor: UnitPoint,
        font: Font,
        alpha: Double,
        in context: inout GraphicsContext
    ) {
        let r = Double((colorRGB >> 16) & 0xFF) / 255.0
        let g = Double((colorRGB >> 8) & 0xFF) / 255.0
        let b = Double(colorRGB & 0xFF) / 255.0
        let fillColor = Color(.sRGB, red: r, green: g, blue: b, opacity: alpha)
        let shadowColor = Color.black.opacity(alpha * 0.85)

        let shadowText = Text(text).font(font).foregroundStyle(shadowColor)
        context.draw(shadowText, at: CGPoint(x: point.x + 1.2, y: point.y + 1.2), anchor: anchor)

        let mainText = Text(text).font(font).foregroundStyle(fillColor)
        context.draw(mainText, at: point, anchor: anchor)
    }
}
