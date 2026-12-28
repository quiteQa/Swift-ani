import Foundation
import os

/// Ordered log severity levels (`OFF -> ERROR -> WARN -> INFO -> DEBUG`).
public enum AniLogLevel: Int, Codable, CaseIterable, Comparable, Sendable {
    case off = 0
    case error = 1
    case warning = 2
    case info = 3
    case debug = 4

    public static func < (lhs: AniLogLevel, rhs: AniLogLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var label: String {
        switch self {
        case .off: "OFF"
        case .error: "ERROR"
        case .warning: "WARN"
        case .info: "INFO"
        case .debug: "DEBUG"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let intVal = try? container.decode(Int.self), let parsed = AniLogLevel(rawValue: intVal) {
            self = parsed
            return
        }
        if let strVal = try? container.decode(String.self) {
            switch strVal.uppercased() {
            case "ERROR": self = .error
            case "WARN", "WARNING": self = .warning
            case "INFO": self = .info
            case "DEBUG": self = .debug
            default: self = .off
            }
            return
        }
        self = .off
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(label)
    }
}

/// Actor managing daily rolling UTF-8 log files with configurable level filtering (defaults to `.off`).
public actor DailyRollingFileLogWriter {
    private let logsDirectory: URL
    private let maxRetentionDays: Int
    private let fileManager: FileManager
    private let dateFormatter: DateFormatter
    private var minimumLevel: AniLogLevel
    private var pendingStartupError: (message: String, date: Date)?

    public init(
        logsDirectory: URL,
        maxRetentionDays: Int = 7,
        minimumLevel: AniLogLevel = .off,
        fileManager: FileManager = .default,
        startupError: String? = nil
    ) {
        self.logsDirectory = logsDirectory
        self.maxRetentionDays = maxRetentionDays
        self.minimumLevel = minimumLevel
        self.pendingStartupError = startupError.map { (message: $0, date: Date()) }
        self.fileManager = fileManager
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        self.dateFormatter = formatter
    }

    public func setMinimumLevel(_ level: AniLogLevel) {
        minimumLevel = level
    }

    public func currentMinimumLevel() -> AniLogLevel {
        minimumLevel
    }

    public func append(level: AniLogLevel, category: String, message: String, date: Date = Date()) {
        guard minimumLevel != .off, level != .off, level <= minimumLevel else {
            return
        }
        _ = writeLogLine(formatLine(level: level, category: category, message: message, date: date), date: date)
    }

    /// Persists the error that made startup fall back, independently of the log level.
    public func flushStartupError() {
        guard let error = pendingStartupError else { return }
        let line = formatLine(level: .error, category: "Database", message: error.message, date: error.date)
        if writeLogLine(line, date: error.date) {
            pendingStartupError = nil
        }
    }

    private func formatLine(level: AniLogLevel, category: String, message: String, date: Date) -> String {
        let timestamp = ISO8601DateFormatter().string(from: date)
        return "[\(timestamp)] [\(level.label)] [\(category)] \(message)\n"
    }

    private func writeLogLine(_ line: String, date: Date) -> Bool {
        do {
            try fileManager.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
            let fileURL = logFileURL(for: date)
            let data = Data(line.utf8)

            if fileManager.fileExists(atPath: fileURL.path) {
                let handle = try FileHandle(forWritingTo: fileURL)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } else {
                try data.write(to: fileURL, options: .atomic)
                pruneOldLogs(referenceDate: date)
            }
            return true
        } catch {
            return false
        }
    }

    public func listLogFiles() -> [URL] {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: logsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return urls
            .filter { $0.pathExtension == "log" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    public func readLog(at url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    /// Concatenates all retained daily log files in chronological order for export.
    public func exportCombinedLogsData() -> Data {
        flushStartupError()
        let files = listLogFiles().reversed()
        guard !files.isEmpty || pendingStartupError != nil else {
            let header = "# Animeko Logs (level: \(minimumLevel.label))\n"
            return Data(header.utf8)
        }
        var combined = "# Animeko Logs Export (\(ISO8601DateFormatter().string(from: Date())), level: \(minimumLevel.label))\n"
        for url in files {
            combined.append("\n===== \(url.lastPathComponent) =====\n")
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                combined.append(text)
            }
        }
        if let error = pendingStartupError {
            combined.append("\n")
            combined.append(formatLine(level: .error, category: "Database", message: error.message, date: error.date))
        }
        return Data(combined.utf8)
    }

    public func clearAllLogs() {
        pendingStartupError = nil
        for url in listLogFiles() {
            try? fileManager.removeItem(at: url)
        }
    }

    private func logFileURL(for date: Date) -> URL {
        logsDirectory.appendingPathComponent("ani-\(dateFormatter.string(from: date)).log")
    }

    private func pruneOldLogs(referenceDate: Date) {
        let cutoff = Calendar(identifier: .gregorian).date(byAdding: .day, value: -maxRetentionDays, to: referenceDate)
        guard let cutoff else { return }
        let cutoffName = "ani-\(dateFormatter.string(from: cutoff)).log"
        for url in listLogFiles() where url.lastPathComponent < cutoffName {
            try? fileManager.removeItem(at: url)
        }
    }
}

/// Unified logger forwarding to `os.Logger` and an optional `DailyRollingFileLogWriter`.
public struct AniLogger: Sendable {
    private let category: String
    private let osLogger: Logger
    private let fileWriter: DailyRollingFileLogWriter?

    public init(category: String, subsystem: String = "org.animeko.animeko", fileWriter: DailyRollingFileLogWriter? = nil) {
        self.category = category
        self.osLogger = Logger(subsystem: subsystem, category: category)
        self.fileWriter = fileWriter
    }

    public func debug(_ message: String) {
        osLogger.debug("\(message, privacy: .public)")
        if let fileWriter {
            Task { await fileWriter.append(level: .debug, category: category, message: message) }
        }
    }

    public func info(_ message: String) {
        osLogger.info("\(message, privacy: .public)")
        if let fileWriter {
            Task { await fileWriter.append(level: .info, category: category, message: message) }
        }
    }

    public func warning(_ message: String) {
        osLogger.warning("\(message, privacy: .public)")
        if let fileWriter {
            Task { await fileWriter.append(level: .warning, category: category, message: message) }
        }
    }

    public func error(_ message: String) {
        osLogger.error("\(message, privacy: .public)")
        if let fileWriter {
            Task { await fileWriter.append(level: .error, category: category, message: message) }
        }
    }
}
