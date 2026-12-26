import Foundation
import os

/// Log severity levels for Animeko structured and file logging.
public enum AniLogLevel: String, Sendable {
    case debug = "DEBUG"
    case info = "INFO"
    case warning = "WARN"
    case error = "ERROR"
}

/// Actor managing daily rolling UTF-8 log files for in-app viewing and export.
public actor DailyRollingFileLogWriter {
    private let logsDirectory: URL
    private let maxRetentionDays: Int
    private let fileManager: FileManager
    private let dateFormatter: DateFormatter

    public init(logsDirectory: URL, maxRetentionDays: Int = 7, fileManager: FileManager = .default) {
        self.logsDirectory = logsDirectory
        self.maxRetentionDays = maxRetentionDays
        self.fileManager = fileManager
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        self.dateFormatter = formatter
    }

    public func append(level: AniLogLevel, category: String, message: String, date: Date = Date()) {
        do {
            try fileManager.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
            let fileURL = logFileURL(for: date)
            let timestamp = ISO8601DateFormatter().string(from: date)
            let line = "[\(timestamp)] [\(level.rawValue)] [\(category)] \(message)\n"
            guard let data = line.data(using: .utf8) else { return }

            if fileManager.fileExists(atPath: fileURL.path) {
                let handle = try FileHandle(forWritingTo: fileURL)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } else {
                try data.write(to: fileURL, options: .atomic)
                pruneOldLogs(referenceDate: date)
            }
        } catch {
            // File logging failures must not impact application flow.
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
