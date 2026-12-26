import AniCore
import Foundation
import SwiftUI

/// Renders parsed BBCode `RichText` with inline formatting, tap-to-reveal spoiler masks,
/// quote callouts, Bangumi stickers, and clickable images/links.
public struct RichTextView: View {
    public let richText: RichText
    public let onImageTap: ((URL) -> Void)?

    @State private var revealedMaskIndices: Set<Int> = []

    public init(richText: RichText, onImageTap: ((URL) -> Void)? = nil) {
        self.richText = richText
        self.onImageTap = onImageTap
    }

    public init(bbcode: String, onImageTap: ((URL) -> Void)? = nil) {
        self.richText = BBCodeParser.parse(bbcode)
        self.onImageTap = onImageTap
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { blockIndex, block in
                switch block {
                case .inline(let items):
                    inlineTextView(items: items, blockIndex: blockIndex)
                case .stickerRow(let stickers):
                    HStack(spacing: 4) {
                        ForEach(Array(stickers.enumerated()), id: \.offset) { _, sticker in
                            AniAsyncImage(url: sticker.url, contentMode: .fit)
                                .frame(width: 24, height: 24)
                                .accessibilityLabel(sticker.fallbackText)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                case .quote(let inner):
                    RichTextView(richText: inner, onImageTap: onImageTap)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 10)
                        .padding(.vertical, 6)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color.accentColor.opacity(0.6))
                                .frame(width: 3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .image(let urlString, _, _):
                    if let url = URL(string: urlString) {
                        Button {
                            onImageTap?(url)
                        } label: {
                            AniAsyncImage(url: url, contentMode: .fit)
                                .frame(maxHeight: 240)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private enum RenderBlock {
        case inline([RichElement])
        case stickerRow([(url: URL, fallbackText: String)])
        case quote(RichText)
        case image(url: String, width: Int?, height: Int?)
    }

    private static func bangumiStickerURL(id: Int) -> URL? {
        switch id {
        case 1...23:
            URL(string: "https://bgm.tv/img/smiles/bgm/\(String(format: "%02d", id)).png")
        case 24...125:
            URL(string: "https://bgm.tv/img/smiles/tv/\(String(format: "%02d", id - 23)).gif")
        default:
            nil
        }
    }

    private var blocks: [RenderBlock] {
        var result: [RenderBlock] = []
        var currentInline: [RichElement] = []
        var currentStickers: [(url: URL, fallbackText: String)] = []

        func flushInline() {
            if !currentInline.isEmpty {
                result.append(.inline(currentInline))
                currentInline.removeAll()
            }
        }

        func flushStickers() {
            if !currentStickers.isEmpty {
                result.append(.stickerRow(currentStickers))
                currentStickers.removeAll()
            }
        }

        for element in richText.elements {
            switch element {
            case .quote(let contents, _):
                flushInline()
                flushStickers()
                result.append(.quote(contents))
            case .image(let url, let w, let h, _):
                flushInline()
                flushStickers()
                result.append(.image(url: url, width: w, height: h))
            case .bangumiSticker(let id, _):
                if let url = Self.bangumiStickerURL(id: id) {
                    flushInline()
                    currentStickers.append((url: url, fallbackText: "[bgm\(id)]"))
                } else {
                    flushStickers()
                    currentInline.append(element)
                }
            case .text, .kanmoji:
                flushStickers()
                currentInline.append(element)
            }
        }
        flushInline()
        flushStickers()
        return result
    }

    @ViewBuilder
    private func inlineTextView(items: [RichElement], blockIndex: Int) -> some View {
        let hasMask = items.contains {
            if case .text(let run) = $0 { return run.isMask }
            return false
        }
        let isRevealed = revealedMaskIndices.contains(blockIndex)
        let attributed = buildAttributedString(from: items, revealMasks: isRevealed)
        let alignment = resolveAlignment(from: items)

        Text(attributed)
            .multilineTextAlignment(alignment)
            .frame(maxWidth: .infinity, alignment: frameAlignment(for: alignment))
            .contentShape(Rectangle())
            .onTapGesture {
                if hasMask {
                    if isRevealed {
                        revealedMaskIndices.remove(blockIndex)
                    } else {
                        revealedMaskIndices.insert(blockIndex)
                    }
                }
            }
    }

    private func buildAttributedString(from items: [RichElement], revealMasks: Bool) -> AttributedString {
        var combined = AttributedString()
        for item in items {
            switch item {
            case .text(let run):
                var segment = AttributedString(run.value)
                let fontSize = CGFloat(max(10, min(run.size, 32)))
                if run.isCode {
                    segment.font = .system(size: fontSize - 1, design: .monospaced)
                    segment.backgroundColor = Color.secondary.opacity(0.15)
                } else {
                    var font = Font.system(size: fontSize)
                    if run.isBold { font = font.bold() }
                    if run.isItalic { font = font.italic() }
                    segment.font = font
                }
                if run.isUnderline { segment.underlineStyle = .single }
                if run.isStrikethrough { segment.strikethroughStyle = .single }
                if let colorStr = run.color, let color = Color(cssColor: colorStr) {
                    segment.foregroundColor = color
                }
                if let jump = run.jumpURL, let url = URL(string: jump) {
                    segment.link = url
                }
                if run.isMask && !revealMasks {
                    segment.foregroundColor = .clear
                    segment.backgroundColor = Color.primary.opacity(0.85)
                } else if run.isMask && revealMasks {
                    segment.backgroundColor = Color.secondary.opacity(0.18)
                }
                combined.append(segment)

            case .bangumiSticker(let id, _):
                var badge = AttributedString(" [bgm\(id)] ")
                badge.font = .caption.bold()
                badge.foregroundColor = .accentColor
                combined.append(badge)

            case .kanmoji(let id, _):
                combined.append(AttributedString(id))

            case .image, .quote:
                break
            }
        }
        return combined
    }

    private func resolveAlignment(from items: [RichElement]) -> TextAlignment {
        for item in items {
            if case .text(let run) = item, run.align != .default {
                switch run.align {
                case .left, .default: return .leading
                case .center: return .center
                case .right: return .trailing
                }
            }
        }
        return .leading
    }

    private func frameAlignment(for alignment: TextAlignment) -> Alignment {
        switch alignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}
