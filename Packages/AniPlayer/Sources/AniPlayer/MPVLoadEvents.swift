/// Associates notifications with the playlist entry created by a specific load command.
struct MPVLoadEvents {
    private var token: UInt64?
    private(set) var entryID: Int64?
    private var started = false
    private var loaded = false
    private(set) var issue: PlaybackIssue = .unknown

    var loadedToken: UInt64? { loaded ? token : nil }

    mutating func observeWarning(_ line: String) {
        guard started, token != nil else { return }
        let hint = PlaybackIssue.classify(line)
        guard hint != .unknown else { return }
        if case .http = hint { issue = hint }
        else if issue == .unknown || issue == .format { issue = hint }
    }

    mutating func expect(_ entryID: Int64, token: UInt64) {
        self = MPVLoadEvents(token: token, entryID: entryID)
    }

    mutating func didStart(_ entryID: Int64) -> UInt64? {
        guard self.entryID == entryID else { return nil }
        started = true
        return token
    }

    mutating func didLoad() -> UInt64? {
        guard started else { return nil }
        loaded = true
        issue = .unknown
        return token
    }

    mutating func didEnd(_ entryID: Int64, redirectedTo nextEntry: Int64? = nil) -> UInt64? {
        guard self.entryID == entryID else { return nil }
        let endedToken = token
        self = MPVLoadEvents(token: nextEntry == nil ? nil : endedToken, entryID: nextEntry)
        return endedToken
    }
}
