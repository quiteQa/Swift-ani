import Foundation

/// Atomic JSON file persistence actor used for preferences, subscriptions, and auxiliary stores.
public actor FileJSONStore<Value: Codable & Sendable> {
    private let fileURL: URL
    private let defaultValue: Value
    private var cached: Value?

    public init(fileURL: URL, defaultValue: Value) {
        self.fileURL = fileURL
        self.defaultValue = defaultValue
    }

    public func read() -> Value {
        if let cached { return cached }
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(Value.self, from: data) else {
            cached = defaultValue
            return defaultValue
        }
        cached = decoded
        return decoded
    }

    @discardableResult
    public func update(_ mutate: (inout Value) -> Void) throws -> Value {
        var current = read()
        mutate(&current)
        try write(current)
        return current
    }

    public func write(_ value: Value) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)
        try data.write(to: fileURL, options: .atomic)
        cached = value
    }

    public func exportJSONData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(read())
    }

    public func importJSONData(_ data: Data) throws -> Value {
        let decoded = try JSONDecoder().decode(Value.self, from: data)
        try write(decoded)
        return decoded
    }
}
