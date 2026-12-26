import Foundation

/// A single decoded Server-Sent Event frame.
public struct ServerSentEvent: Equatable, Sendable {
    public let id: String?
    public let event: String?
    public let data: String
    public let retryMilliseconds: Int?

    public init(id: String? = nil, event: String? = nil, data: String, retryMilliseconds: Int? = nil) {
        self.id = id
        self.event = event
        self.data = data
        self.retryMilliseconds = retryMilliseconds
    }
}

/// Incremental WHATWG Server-Sent Events parser.
public struct SSEParser: Sendable {
    private var currentEvent: String?
    private var currentDataLines: [String] = []
    private var lastEventID: String?
    private var currentRetry: Int?

    public init() {}

    /// Feeds one line (without trailing `\r`/`\n`) and returns a completed event on a blank line.
    public mutating func feed(line: String) -> ServerSentEvent? {
        if line.isEmpty {
            return dispatch()
        }
        if line.hasPrefix(":") {
            return nil
        }

        let field: String
        let value: String
        if let colon = line.firstIndex(of: ":") {
            field = String(line[..<colon])
            var next = line.index(after: colon)
            if next < line.endIndex && line[next] == " " {
                next = line.index(after: next)
            }
            value = String(line[next...])
        } else {
            field = line
            value = ""
        }

        switch field {
        case "event":
            currentEvent = value
        case "data":
            currentDataLines.append(value)
        case "id":
            if !value.contains("\0") {
                lastEventID = value
            }
        case "retry":
            if let ms = Int(value), ms >= 0 {
                currentRetry = ms
            }
        default:
            break
        }
        return nil
    }

    /// Flushes any pending event when the underlying stream ends cleanly.
    public mutating func finish() -> ServerSentEvent? {
        dispatch()
    }

    private mutating func dispatch() -> ServerSentEvent? {
        defer {
            currentEvent = nil
            currentDataLines.removeAll(keepingCapacity: true)
            currentRetry = nil
        }
        guard !currentDataLines.isEmpty else { return nil }
        return ServerSentEvent(
            id: lastEventID,
            event: currentEvent,
            data: currentDataLines.joined(separator: "\n"),
            retryMilliseconds: currentRetry
        )
    }
}
