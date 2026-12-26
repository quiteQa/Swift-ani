import Foundation

/// Parsed rich text document produced by `BBCodeParser`.
public struct RichText: Equatable, Hashable, Sendable {
    public let elements: [RichElement]

    public init(elements: [RichElement]) {
        self.elements = elements
    }

    public static let empty = RichText(elements: [])
}

/// Elements mirroring Animeko's BBCode AST (`RichElement.kt`).
public enum RichElement: Equatable, Hashable, Sendable {
    public enum TextAlign: String, Equatable, Hashable, Sendable {
        case `default`
        case left
        case center
        case right
    }

    public struct TextRun: Equatable, Hashable, Sendable {
        public static let defaultSize = 16

        public let value: String
        public let size: Int
        public let color: String?
        public let isBold: Bool
        public let isItalic: Bool
        public let isUnderline: Bool
        public let isStrikethrough: Bool
        public let isMask: Bool
        public let isCode: Bool
        public let align: TextAlign
        public let jumpURL: String?

        public init(
            value: String,
            size: Int = Self.defaultSize,
            color: String? = nil,
            isBold: Bool = false,
            isItalic: Bool = false,
            isUnderline: Bool = false,
            isStrikethrough: Bool = false,
            isMask: Bool = false,
            isCode: Bool = false,
            align: TextAlign = .default,
            jumpURL: String? = nil
        ) {
            self.value = value
            self.size = size
            self.color = color
            self.isBold = isBold
            self.isItalic = isItalic
            self.isUnderline = isUnderline
            self.isStrikethrough = isStrikethrough
            self.isMask = isMask
            self.isCode = isCode
            self.align = align
            self.jumpURL = jumpURL
        }
    }

    case text(TextRun)
    case image(url: String, width: Int?, height: Int?, jumpURL: String?)
    case quote(contents: RichText, jumpURL: String?)
    case bangumiSticker(id: Int, jumpURL: String?)
    case kanmoji(id: String, jumpURL: String?)

    public var jumpURL: String? {
        switch self {
        case .text(let run): run.jumpURL
        case .image(_, _, _, let jumpURL): jumpURL
        case .quote(_, let jumpURL): jumpURL
        case .bangumiSticker(_, let jumpURL): jumpURL
        case .kanmoji(_, let jumpURL): jumpURL
        }
    }
}

/// Native Swift recursive-descent BBCode parser implementing `BBCode.g4`.
public enum BBCodeParser {
    private static let kanmojiTokens: [String] = [
        "(=///=)", "(= =')", "(=.,=)",
        "(=A=)", "(=w=)", "(-w=)", "(S_S)", "(=v=)", "(@_@)", "(=W=)",
        "(TAT)", "(T_T)", "(='=)", "(=3=)", "(LOL)", "(:P)",
    ]

    private struct StyleContext {
        var size: Int = RichElement.TextRun.defaultSize
        var color: String? = nil
        var isBold: Bool = false
        var isItalic: Bool = false
        var isUnderline: Bool = false
        var isStrikethrough: Bool = false
        var isCode: Bool = false
        var isMask: Bool = false
        var align: RichElement.TextAlign = .default
        var jumpURL: String? = nil
    }

    public static func parse(_ input: String) -> RichText {
        guard !input.isEmpty else { return .empty }
        let chars = Array(input)
        var index = 0
        let elements = parseSection(chars: chars, index: &index, closingTag: nil, context: StyleContext())
        return RichText(elements: coalesceAdjacentText(elements))
    }

    private static func parseSection(
        chars: [Character],
        index: inout Int,
        closingTag: String?,
        context: StyleContext
    ) -> [RichElement] {
        var elements: [RichElement] = []
        var plainBuffer = ""

        func flushPlain() {
            guard !plainBuffer.isEmpty else { return }
            elements.append(.text(RichElement.TextRun(
                value: plainBuffer,
                size: context.size,
                color: context.color,
                isBold: context.isBold,
                isItalic: context.isItalic,
                isUnderline: context.isUnderline,
                isStrikethrough: context.isStrikethrough,
                isMask: context.isMask,
                isCode: context.isCode,
                align: context.align,
                jumpURL: context.jumpURL
            )))
            plainBuffer.removeAll(keepingCapacity: true)
        }

        while index < chars.count {
            if let closingTag, matchClosingTag(closingTag, chars: chars, index: index) != nil {
                flushPlain()
                return elements
            }

            let ch = chars[index]
            if ch == "(" {
                if let (stickerID, nextIndex) = parseBgmSticker(chars: chars, index: index) {
                    flushPlain()
                    elements.append(.bangumiSticker(id: stickerID, jumpURL: context.jumpURL))
                    index = nextIndex
                    continue
                }
                if let (kanmoji, nextIndex) = parseKanmoji(chars: chars, index: index) {
                    flushPlain()
                    elements.append(.kanmoji(id: kanmoji, jumpURL: context.jumpURL))
                    index = nextIndex
                    continue
                }
            } else if ch == "[" {
                if let parsed = parseTag(chars: chars, index: &index, context: context) {
                    flushPlain()
                    elements.append(contentsOf: parsed)
                    continue
                }
            }

            plainBuffer.append(ch)
            index += 1
        }

        flushPlain()
        return elements
    }

    private static func parseTag(
        chars: [Character],
        index: inout Int,
        context: StyleContext
    ) -> [RichElement]? {
        guard index < chars.count, chars[index] == "[" else { return nil }
        guard let closeBracket = chars[index...].firstIndex(of: "]") else { return nil }

        let header = String(chars[(index + 1)..<closeBracket])
        guard !header.isEmpty, !header.hasPrefix("/") else { return nil }

        let tagName: String
        let attribute: String?
        if let eq = header.firstIndex(of: "=") {
            tagName = header[..<eq].lowercased()
            var attr = String(header[header.index(after: eq)...])
            if attr.count >= 2 && attr.hasPrefix("\"") && attr.hasSuffix("\"") {
                attr = String(attr.dropFirst().dropLast())
            }
            attribute = attr
        } else {
            tagName = header.lowercased()
            attribute = nil
        }

        let afterOpen = closeBracket + 1

        switch tagName {
        case "b", "i", "u", "s", "code", "mask", "center", "left", "right":
            guard attribute == nil else { return nil }
            guard hasClosingTag(tagName, chars: chars, from: afterOpen) else { return nil }
            var childContext = context
            switch tagName {
            case "b": childContext.isBold = true
            case "i": childContext.isItalic = true
            case "u": childContext.isUnderline = true
            case "s": childContext.isStrikethrough = true
            case "code": childContext.isCode = true
            case "mask": childContext.isMask = true
            case "center": childContext.align = .center
            case "left": childContext.align = .left
            case "right": childContext.align = .right
            default: break
            }
            index = afterOpen
            let inner = parseSection(chars: chars, index: &index, closingTag: tagName, context: childContext)
            if let endIndex = matchClosingTag(tagName, chars: chars, index: index) {
                index = endIndex
            }
            return inner

        case "size":
            guard let attribute, let parsedSize = Int(attribute) else { return nil }
            guard hasClosingTag("size", chars: chars, from: afterOpen) else { return nil }
            var childContext = context
            childContext.size = parsedSize
            index = afterOpen
            let inner = parseSection(chars: chars, index: &index, closingTag: "size", context: childContext)
            if let endIndex = matchClosingTag("size", chars: chars, index: index) {
                index = endIndex
            }
            return inner

        case "color":
            guard let attribute, !attribute.isEmpty else { return nil }
            guard hasClosingTag("color", chars: chars, from: afterOpen) else { return nil }
            var childContext = context
            childContext.color = attribute
            index = afterOpen
            let inner = parseSection(chars: chars, index: &index, closingTag: "color", context: childContext)
            if let endIndex = matchClosingTag("color", chars: chars, index: index) {
                index = endIndex
            }
            return inner

        case "quote":
            guard attribute == nil else { return nil }
            guard hasClosingTag("quote", chars: chars, from: afterOpen) else { return nil }
            index = afterOpen
            let inner = parseSection(chars: chars, index: &index, closingTag: "quote", context: StyleContext())
            if let endIndex = matchClosingTag("quote", chars: chars, index: index) {
                index = endIndex
            }
            return [.quote(contents: RichText(elements: coalesceAdjacentText(inner)), jumpURL: context.jumpURL)]

        case "url":
            guard hasClosingTag("url", chars: chars, from: afterOpen) else { return nil }
            if let href = attribute {
                var childContext = context
                childContext.jumpURL = href
                index = afterOpen
                let inner = parseSection(chars: chars, index: &index, closingTag: "url", context: childContext)
                if let endIndex = matchClosingTag("url", chars: chars, index: index) {
                    index = endIndex
                }
                return inner
            } else if let closeRange = findClosingTagRange("url", chars: chars, from: afterOpen) {
                let href = String(chars[afterOpen..<closeRange.lowerBound])
                index = closeRange.upperBound
                guard !href.isEmpty else { return [] }
                return [.text(RichElement.TextRun(
                    value: href,
                    size: context.size,
                    color: context.color,
                    isBold: context.isBold,
                    isItalic: context.isItalic,
                    isUnderline: context.isUnderline,
                    isStrikethrough: context.isStrikethrough,
                    isMask: context.isMask,
                    isCode: context.isCode,
                    align: context.align,
                    jumpURL: href
                ))]
            }
            return nil

        case "img":
            guard let closeRange = findClosingTagRange("img", chars: chars, from: afterOpen) else { return nil }
            let url = String(chars[afterOpen..<closeRange.lowerBound])
            var width: Int?
            var height: Int?
            if let attribute {
                let parts = attribute.split(separator: ",")
                if parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]) {
                    width = w
                    height = h
                }
            }
            index = closeRange.upperBound
            return [.image(url: url, width: width, height: height, jumpURL: context.jumpURL)]

        default:
            return nil
        }
    }

    private static func parseBgmSticker(chars: [Character], index: Int) -> (Int, Int)? {
        guard index + 5 < chars.count else { return nil }
        let prefix = String(chars[index..<(index + 4)]).lowercased()
        guard prefix == "(bgm" else { return nil }
        var cursor = index + 4
        var digits = ""
        while cursor < chars.count, chars[cursor].isASCII, chars[cursor].isNumber {
            digits.append(chars[cursor])
            cursor += 1
        }
        guard !digits.isEmpty, cursor < chars.count, chars[cursor] == ")", let id = Int(digits) else {
            return nil
        }
        return (id, cursor + 1)
    }

    private static func parseKanmoji(chars: [Character], index: Int) -> (String, Int)? {
        for token in kanmojiTokens {
            let tokenChars = Array(token)
            if index + tokenChars.count <= chars.count {
                var matched = true
                for i in 0..<tokenChars.count where chars[index + i] != tokenChars[i] {
                    matched = false
                    break
                }
                if matched {
                    return (token, index + tokenChars.count)
                }
            }
        }
        return nil
    }

    private static func matchClosingTag(_ tag: String, chars: [Character], index: Int) -> Int? {
        let expected = Array("[/\(tag)]")
        guard index + expected.count <= chars.count else { return nil }
        for i in 0..<expected.count {
            if String(chars[index + i]).lowercased() != String(expected[i]) {
                return nil
            }
        }
        return index + expected.count
    }

    private static func hasClosingTag(_ tag: String, chars: [Character], from start: Int) -> Bool {
        findClosingTagRange(tag, chars: chars, from: start) != nil
    }

    private static func findClosingTagRange(_ tag: String, chars: [Character], from start: Int) -> Range<Int>? {
        var cursor = start
        while cursor < chars.count {
            if chars[cursor] == "[", let end = matchClosingTag(tag, chars: chars, index: cursor) {
                return cursor..<end
            }
            cursor += 1
        }
        return nil
    }

    private static func coalesceAdjacentText(_ elements: [RichElement]) -> [RichElement] {
        var result: [RichElement] = []
        result.reserveCapacity(elements.count)
        for element in elements {
            if case .text(let next) = element,
               case .text(let prev) = result.last,
               prev.size == next.size,
               prev.color == next.color,
               prev.isBold == next.isBold,
               prev.isItalic == next.isItalic,
               prev.isUnderline == next.isUnderline,
               prev.isStrikethrough == next.isStrikethrough,
               prev.isMask == next.isMask,
               prev.isCode == next.isCode,
               prev.align == next.align,
               prev.jumpURL == next.jumpURL {
                result[result.count - 1] = .text(RichElement.TextRun(
                    value: prev.value + next.value,
                    size: prev.size,
                    color: prev.color,
                    isBold: prev.isBold,
                    isItalic: prev.isItalic,
                    isUnderline: prev.isUnderline,
                    isStrikethrough: prev.isStrikethrough,
                    isMask: prev.isMask,
                    isCode: prev.isCode,
                    align: prev.align,
                    jumpURL: prev.jumpURL
                ))
            } else {
                result.append(element)
            }
        }
        return result
    }
}
