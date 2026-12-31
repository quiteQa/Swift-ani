import AniCore
import CryptoKit
import Foundation
import Network

// MARK: - Bencode Codec (BEP 3)

public enum BencodeValue: Equatable, Sendable {
    case integer(Int64)
    case bytes(Data)
    case list([BencodeValue])
    case dictionary([String: BencodeValue])

    public var stringValue: String? {
        if case .bytes(let data) = self { return String(data: data, encoding: .utf8) }
        return nil
    }

    public var intValue: Int64? {
        if case .integer(let v) = self { return v }
        return nil
    }

    public var dataValue: Data? {
        if case .bytes(let data) = self { return data }
        return nil
    }

    public var listValue: [BencodeValue]? {
        if case .list(let items) = self { return items }
        return nil
    }

    public var dictValue: [String: BencodeValue]? {
        if case .dictionary(let dict) = self { return dict }
        return nil
    }
}

public enum BencodeError: Error, LocalizedError, Equatable, Sendable {
    case unexpectedEndOfData
    case invalidSyntax(Int)

    public var errorDescription: String? {
        switch self {
        case .unexpectedEndOfData: return "Unexpected end of bencoded data"
        case .invalidSyntax(let offset): return "Invalid bencode syntax at offset \(offset)"
        }
    }
}

public enum BencodeCodec {
    public static func decode(_ data: Data) throws -> BencodeValue {
        let bytes = [UInt8](data)
        var cursor = 0
        return try parseValue(bytes: bytes, cursor: &cursor)
    }

    /// Decodes a single bencoded value and returns the byte offset immediately after it (used for BEP 9 ut_metadata).
    public static func decodeWithEndOffset(_ data: Data) throws -> (value: BencodeValue, endOffset: Int) {
        let bytes = [UInt8](data)
        var cursor = 0
        let val = try parseValue(bytes: bytes, cursor: &cursor)
        return (val, cursor)
    }

    /// Decodes a torrent file and simultaneously extracts the exact raw byte slice of the `info` dictionary for SHA-1 infoHash computation.
    public static func decodeTorrentWithRawInfo(_ data: Data) throws -> (root: BencodeValue, rawInfoBytes: Data?) {
        let bytes = [UInt8](data)
        var cursor = 0
        guard cursor < bytes.count, bytes[cursor] == UInt8(ascii: "d") else {
            throw BencodeError.invalidSyntax(0)
        }
        cursor += 1
        var dict: [String: BencodeValue] = [:]
        var rawInfo: Data?

        while cursor < bytes.count && bytes[cursor] != UInt8(ascii: "e") {
            let keyVal = try parseBytes(bytes: bytes, cursor: &cursor)
            let key = String(data: keyVal, encoding: .utf8) ?? ""
            let valueStart = cursor
            let value = try parseValue(bytes: bytes, cursor: &cursor)
            let valueEnd = cursor
            if key == "info" {
                rawInfo = Data(bytes[valueStart..<valueEnd])
            }
            dict[key] = value
        }
        guard cursor < bytes.count else { throw BencodeError.unexpectedEndOfData }
        return (.dictionary(dict), rawInfo)
    }

    public static func encode(_ value: BencodeValue) -> Data {
        var out = Data()
        write(value, into: &out)
        return out
    }

    private static func write(_ value: BencodeValue, into out: inout Data) {
        switch value {
        case .integer(let v):
            out.append("i\(v)e".data(using: .ascii)!)
        case .bytes(let data):
            out.append("\(data.count):".data(using: .ascii)!)
            out.append(data)
        case .list(let items):
            out.append(UInt8(ascii: "l"))
            for item in items { write(item, into: &out) }
            out.append(UInt8(ascii: "e"))
        case .dictionary(let dict):
            out.append(UInt8(ascii: "d"))
            for key in dict.keys.sorted() {
                let keyData = Data(key.utf8)
                out.append("\(keyData.count):".data(using: .ascii)!)
                out.append(keyData)
                write(dict[key]!, into: &out)
            }
            out.append(UInt8(ascii: "e"))
        }
    }

    private static func parseValue(bytes: [UInt8], cursor: inout Int, depth: Int = 0) throws -> BencodeValue {
        guard cursor < bytes.count else { throw BencodeError.unexpectedEndOfData }
        guard depth < 64 else { throw BencodeError.invalidSyntax(cursor) }
        switch bytes[cursor] {
        case UInt8(ascii: "i"):
            cursor += 1
            let start = cursor
            while cursor < bytes.count && bytes[cursor] != UInt8(ascii: "e") { cursor += 1 }
            guard cursor < bytes.count else { throw BencodeError.unexpectedEndOfData }
            guard let numStr = String(bytes: bytes[start..<cursor], encoding: .ascii),
                  let num = Int64(numStr) else {
                throw BencodeError.invalidSyntax(start)
            }
            cursor += 1
            return .integer(num)

        case UInt8(ascii: "l"):
            cursor += 1
            var items: [BencodeValue] = []
            while cursor < bytes.count && bytes[cursor] != UInt8(ascii: "e") {
                items.append(try parseValue(bytes: bytes, cursor: &cursor, depth: depth + 1))
            }
            guard cursor < bytes.count else { throw BencodeError.unexpectedEndOfData }
            cursor += 1
            return .list(items)

        case UInt8(ascii: "d"):
            cursor += 1
            var dict: [String: BencodeValue] = [:]
            while cursor < bytes.count && bytes[cursor] != UInt8(ascii: "e") {
                let keyData = try parseBytes(bytes: bytes, cursor: &cursor)
                let key = String(data: keyData, encoding: .utf8) ?? ""
                dict[key] = try parseValue(bytes: bytes, cursor: &cursor, depth: depth + 1)
            }
            guard cursor < bytes.count else { throw BencodeError.unexpectedEndOfData }
            cursor += 1
            return .dictionary(dict)

        case UInt8(ascii: "0")...UInt8(ascii: "9"):
            return .bytes(try parseBytes(bytes: bytes, cursor: &cursor))

        default:
            throw BencodeError.invalidSyntax(cursor)
        }
    }

    private static func parseBytes(bytes: [UInt8], cursor: inout Int) throws -> Data {
        let start = cursor
        while cursor < bytes.count && bytes[cursor] != UInt8(ascii: ":") { cursor += 1 }
        guard cursor < bytes.count else { throw BencodeError.unexpectedEndOfData }
        guard let lenStr = String(bytes: bytes[start..<cursor], encoding: .ascii),
              let length = Int(lenStr), length >= 0 else {
            throw BencodeError.invalidSyntax(start)
        }
        cursor += 1
        guard length <= bytes.count - cursor else { throw BencodeError.unexpectedEndOfData }
        let slice = Data(bytes[cursor..<(cursor + length)])
        cursor += length
        return slice
    }
}

// MARK: - Magnet URI & Torrent Metadata

public struct MagnetURI: Equatable, Sendable {
    public let infoHash: Data
    public let infoHashHex: String
    public let displayName: String?
    public let trackers: [String]

    public static let defaultPublicTrackers: [String] = [
        "http://nyaa.tracker.wf:7777/announce",
        "http://open.acgnxtracker.com:80/announce",
        "http://tracker.opentrackr.org:1337/announce",
        "udp://tracker.opentrackr.org:1337/announce",
        "udp://open.stealth.si:80/announce",
    ]

    public init?(uri: String) {
        guard uri.lowercased().hasPrefix("magnet:?"),
              let components = URLComponents(string: uri),
              let items = components.queryItems else {
            return nil
        }
        var rawHash: Data?
        var dn: String?
        var trs: [String] = []

        for item in items {
            switch item.name.lowercased() {
            case "xt":
                if let val = item.value, val.lowercased().hasPrefix("urn:btih:") {
                    let token = String(val.dropFirst("urn:btih:".count))
                    if token.count == 40, let hex = Self.decodeHex(token) {
                        rawHash = hex
                    } else if token.count == 32, let b32 = Self.decodeBase32(token) {
                        rawHash = b32
                    }
                }
            case "dn":
                dn = item.value
            case "tr":
                if let tr = item.value, !tr.isEmpty { trs.append(tr) }
            default:
                break
            }
        }
        guard let hash = rawHash, hash.count == 20 else { return nil }
        self.infoHash = hash
        self.infoHashHex = hash.map { String(format: "%02x", $0) }.joined()
        self.displayName = dn
        self.trackers = trs.isEmpty ? Self.defaultPublicTrackers : Array(Set(trs + Self.defaultPublicTrackers))
    }

    private static func decodeHex(_ hex: String) -> Data? {
        var data = Data(capacity: hex.count / 2)
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2)
            guard let byte = UInt8(hex[idx..<next], radix: 16) else { return nil }
            data.append(byte)
            idx = next
        }
        return data
    }

    private static func decodeBase32(_ input: String) -> Data? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var lookup: [Character: UInt32] = [:]
        for (i, ch) in alphabet.enumerated() { lookup[ch] = UInt32(i) }

        var buffer: UInt32 = 0
        var bitsLeft = 0
        var out = Data()
        for ch in input.uppercased() {
            guard let val = lookup[ch] else { return nil }
            buffer = (buffer << 5) | val
            bitsLeft += 5
            if bitsLeft >= 8 {
                bitsLeft -= 8
                out.append(UInt8((buffer >> bitsLeft) & 0xFF))
            }
        }
        return out.count == 20 ? out : nil
    }
}

public struct TorrentFileDescriptor: Equatable, Sendable {
    public let path: String
    public let offset: Int64
    public let length: Int64

    public var isNativeAVPlayerPlayable: Bool {
        let lower = path.lowercased()
        return lower.hasSuffix(".mp4") || lower.hasSuffix(".mov") || lower.hasSuffix(".m4v")
    }

    public var isVideoFile: Bool {
        let lower = path.lowercased()
        return isNativeAVPlayerPlayable || lower.hasSuffix(".mkv") || lower.hasSuffix(".webm") || lower.hasSuffix(".avi")
    }
}

public struct TorrentMetadata: Equatable, Sendable {
    static let maxTorrentFileBytes = 16 * 1024 * 1024
    public let infoHash: Data
    public let infoHashHex: String
    public let name: String
    public let pieceLength: Int
    public let pieceHashes: [Data]
    public let totalLength: Int64
    public let files: [TorrentFileDescriptor]
    public let trackers: [String]
    public let isPrivate: Bool

    public var primaryVideoFile: TorrentFileDescriptor {
        files.filter(\.isVideoFile).max(by: { $0.length < $1.length }) ?? files[0]
    }

    func videoIndex(episodeSort: String?) -> Int? {
        let playable = files.indices.filter { files[$0].isVideoFile && files[$0].length > 0 }
        if playable.count == 1 { return playable.first }
        guard let episodeSort, let episode = Double(episodeSort), episode.isFinite else { return nil }
        let matches = playable.filter { index in
            let filename = URL(fileURLWithPath: files[index].path).deletingPathExtension().lastPathComponent
            if let explicit = filename.range(of: #"(?i)(?:S\d{1,2}E|\bEP?\s*|第\s*)\d{1,4}(?:\.\d+)?"#, options: .regularExpression),
               let number = filename[explicit].range(of: #"\d+(?:\.\d+)?$"#, options: .regularExpression),
               let parsed = Double(filename[number]) {
                return parsed == episode
            }
            let range = RssMediaSource.parseReleaseMetadata(from: filename, fallbackAlliance: "").episodeRange
            guard case .single(let value) = range, let parsed = Double(value) else { return false }
            return parsed == episode
        }
        return matches.count == 1 ? matches.first : nil
    }

    public static func parse(torrentData: Data) throws -> TorrentMetadata {
        guard torrentData.count <= maxTorrentFileBytes else { throw URLError(.dataLengthExceedsMaximum) }
        let (root, rawInfo) = try BencodeCodec.decodeTorrentWithRawInfo(torrentData)
        guard let rootDict = root.dictValue,
              let infoVal = rootDict["info"] else {
            throw BencodeError.invalidSyntax(0)
        }
        let infoBytes = rawInfo ?? BencodeCodec.encode(infoVal)
        var trackers: [String] = []
        if let announce = rootDict["announce"]?.stringValue { trackers.append(announce) }
        if let announceList = rootDict["announce-list"]?.listValue {
            for tier in announceList {
                for item in tier.listValue ?? [] {
                    if let s = item.stringValue { trackers.append(s) }
                }
            }
        }
        return try parseInfoDictionary(infoBytes, expectedInfoHash: nil, trackers: trackers)
    }

    /// Parses a raw bencoded `info` dictionary (from `.torrent` or BEP 9 `ut_metadata`) and validates SHA-1 `infoHash`.
    public static func parseInfoDictionary(
        _ infoBytes: Data,
        expectedInfoHash: Data? = nil,
        trackers: [String] = []
    ) throws -> TorrentMetadata {
        let hash = Data(Insecure.SHA1.hash(data: infoBytes))
        if let expectedInfoHash, expectedInfoHash != hash {
            throw BencodeError.invalidSyntax(0)
        }
        let infoVal = try BencodeCodec.decode(infoBytes)
        guard let infoDict = infoVal.dictValue,
              let pieceLen = infoDict["piece length"]?.intValue,
              pieceLen > 0, pieceLen <= 16 * 1024 * 1024,
              let piecesBlob = infoDict["pieces"]?.dataValue,
              !piecesBlob.isEmpty, piecesBlob.count.isMultiple(of: 20) else {
            throw BencodeError.invalidSyntax(0)
        }
        let hex = hash.map { String(format: "%02x", $0) }.joined()
        let name = infoDict["name"]?.stringValue ?? hex

        var hashes: [Data] = []
        var offset = 0
        while offset + 20 <= piecesBlob.count {
            hashes.append(piecesBlob.subdata(in: offset..<(offset + 20)))
            offset += 20
        }

        var files: [TorrentFileDescriptor] = []
        var runningOffset: Int64 = 0
        if let multiFiles = infoDict["files"]?.listValue {
            for entry in multiFiles {
                guard let fd = entry.dictValue,
                      let len = fd["length"]?.intValue, len >= 0,
                      let pathParts = fd["path"]?.listValue,
                      len <= Int64.max - runningOffset else { throw BencodeError.invalidSyntax(0) }
                let relPath = pathParts.compactMap(\.stringValue).joined(separator: "/")
                files.append(TorrentFileDescriptor(path: relPath, offset: runningOffset, length: len))
                runningOffset += len
            }
        } else if let singleLen = infoDict["length"]?.intValue {
            files.append(TorrentFileDescriptor(path: name, offset: 0, length: singleLen))
            runningOffset = singleLen
        }
        guard !files.isEmpty, runningOffset > 0,
              (runningOffset - 1) / pieceLen + 1 == Int64(hashes.count) else { throw BencodeError.invalidSyntax(0) }

        let isPrivate = infoDict["private"]?.intValue == 1
        let mergedTrackers = isPrivate ? trackers : trackers + MagnetURI.defaultPublicTrackers
        return TorrentMetadata(
            infoHash: hash,
            infoHashHex: hex,
            name: name,
            pieceLength: Int(pieceLen),
            pieceHashes: hashes,
            totalLength: runningOffset,
            files: files,
            trackers: Array(Set(mergedTrackers)),
            isPrivate: isPrivate
        )
    }
}

// MARK: - Pluggable Engine Snapshot & External Player Bridge

public enum TorrentSessionState: String, Codable, Equatable, Sendable {
    case resolvingMetadata = "解析元数据"
    case selectingFiles = "等待选择文件"
    case checkingFiles = "校验文件"
    case connectingPeers = "连接节点"
    case downloading = "下载中"
    case completed = "已完成"
    case seeding = "做种中"
    case paused = "已暂停"
    case failed = "失败"

    public var isActive: Bool {
        switch self {
        case .resolvingMetadata, .checkingFiles, .connectingPeers, .downloading, .seeding: true
        case .selectingFiles, .completed, .paused, .failed: false
        }
    }
}

public struct TorrentSessionSnapshot: Identifiable, Codable, Equatable, Sendable {
    public let infoHashHex: String
    public let name: String
    public let primaryFileName: String
    public let isNativeAVPlayerPlayable: Bool
    public let totalBytes: Int64
    public let downloadedBytes: Int64
    public let downloadSpeedBytesPerSec: Int64
    public let connectedPeers: Int
    public let discoveredPeers: Int
    public let totalPieces: Int
    public let completedPieces: Int
    public let state: TorrentSessionState
    public let streamURLString: String?
    public let lastError: String?
    public internal(set) var nativeTransfer: NativeTorrentTransfer?

    public var id: String { nativeTransfer == nil ? infoHashHex : "libtorrent:\(infoHashHex)" }
    public var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(downloadedBytes) / Double(totalBytes)))
    }

    public var estimatedSecondsRemaining: TimeInterval? {
        guard state == .downloading, totalBytes > downloadedBytes, downloadSpeedBytesPerSec > 0 else { return nil }
        return Double(totalBytes - downloadedBytes) / Double(downloadSpeedBytesPerSec)
    }
}

/// Tracks verified bytes written to disk over the most recent five one-second buckets.
struct TorrentDownloadRate {
    private static let windowSeconds: Int64 = 5
    private var startedAt: TimeInterval?
    private var bytesBySecond: [Int64: Int64] = [:]

    mutating func start(at uptime: TimeInterval) {
        startedAt = uptime
        bytesBySecond.removeAll(keepingCapacity: true)
    }

    mutating func record(bytes: Int64, at uptime: TimeInterval) {
        guard startedAt != nil, bytes > 0 else { return }
        let second = Int64(uptime)
        let oldest = second - Self.windowSeconds + 1
        bytesBySecond = bytesBySecond.filter { $0.key >= oldest }
        bytesBySecond[second, default: 0] += bytes
    }

    func bytesPerSecond(at uptime: TimeInterval) -> Int64 {
        guard let startedAt else { return 0 }
        let oldest = Int64(uptime) - Self.windowSeconds + 1
        let bytes = bytesBySecond.reduce(Int64(0)) { sum, sample in
            sample.key >= oldest ? sum + sample.value : sum
        }
        let seconds = max(1, min(Double(Self.windowSeconds), uptime - startedAt))
        return Int64(Double(bytes) / seconds)
    }
}

public struct TorrentVideoFile: Identifiable, Sendable {
    public let id: Int
    public let name: String
}

// MARK: - Local 127.0.0.1 HTTP Range Server for Sequential Torrent Streaming

public actor LocalTorrentHTTPServer {
    public typealias RangeDataProvider = @Sendable (_ infoHashHex: String, _ fileIndex: Int, _ range: Range<Int64>) async throws -> Data
    public typealias FileInfoProvider = @Sendable (_ infoHashHex: String, _ fileIndex: Int) async -> (totalLength: Int64, contentType: String)?

    private var listener: NWListener?
    private var port: UInt16?
    private var pendingStart: Task<UInt16, Error>?
    private var fileInfoProvider: FileInfoProvider?
    private var rangeDataProvider: RangeDataProvider?

    public init() {}

    public func configure(
        fileInfoProvider: @escaping FileInfoProvider,
        rangeDataProvider: @escaping RangeDataProvider
    ) {
        self.fileInfoProvider = fileInfoProvider
        self.rangeDataProvider = rangeDataProvider
    }

    public func start() async throws -> UInt16 {
        if let port { return port }
        if let pendingStart { return try await pendingStart.value }
        let task = Task { try await bindListener() }
        pendingStart = task
        defer { pendingStart = nil }
        return try await task.value
    }

    private func bindListener() async throws -> UInt16 {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: params)
        self.listener = listener

        let boundPort: UInt16 = try await withCheckedThrowingContinuation { continuation in
            final class ResumeOnce: @unchecked Sendable {
                private let lock = NSLock()
                private var done = false
                func claim() -> Bool {
                    lock.lock()
                    defer { lock.unlock() }
                    if done { return false }
                    done = true
                    return true
                }
            }
            let once = ResumeOnce()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.claim(), let raw = listener.port?.rawValue {
                        continuation.resume(returning: raw)
                    }
                case .failed(let error):
                    if once.claim() { continuation.resume(throwing: error) }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] conn in
                Task { await self?.handleConnection(conn) }
            }
            listener.start(queue: DispatchQueue(label: "org.animeko.bt-http"))
        }
        self.port = boundPort
        return boundPort
    }

    public func streamURL(forInfoHashHex hash: String, fileIndex: Int, fileExtension: String) async throws -> URL {
        let port = try await start()
        return URL(string: "http://127.0.0.1:\(port)/torrent/\(hash)/\(fileIndex)/video.\(fileExtension)")!
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: DispatchQueue(label: "org.animeko.bt-http.conn"))
        receiveRequest(on: connection, buffer: Data())
    }

    private nonisolated func receiveRequest(on connection: NWConnection, buffer: Data) {
        let limit = 16_384
        guard buffer.count < limit else {
            connection.cancel()
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: limit - buffer.count) { [weak self] data, _, complete, error in
            guard let self, error == nil, let data, !data.isEmpty else {
                connection.cancel()
                return
            }
            let request = buffer + data
            if request.range(of: Data("\r\n\r\n".utf8)) != nil, let text = String(data: request, encoding: .utf8) {
                Task { await self.respond(rawRequest: text, on: connection) }
            } else if complete {
                connection.cancel()
            } else {
                self.receiveRequest(on: connection, buffer: request)
            }
        }
    }

    private func respond(rawRequest: String, on connection: NWConnection) async {
        let lines = rawRequest.components(separatedBy: "\r\n")
        let firstParts = (lines.first ?? "").split(separator: " ")
        let method = firstParts.first.map(String.init) ?? "GET"
        let path = firstParts.dropFirst().first.map(String.init) ?? "/"

        let pathSegments = path.split(separator: "/").map(String.init)
        guard pathSegments.count == 4, pathSegments[0] == "torrent",
              let fileIndex = Int(pathSegments[2]), fileIndex >= 0 else {
            sendAndClose("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", on: connection)
            return
        }
        let infoHash = pathSegments[1]
        guard let info = await fileInfoProvider?(infoHash, fileIndex), info.totalLength > 0 else {
            sendAndClose("HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", on: connection)
            return
        }

        let rangeHeader = lines.first { $0.lowercased().hasPrefix("range:") }
        let isPartial = rangeHeader != nil

        if method == "HEAD" {
            let header = "HTTP/1.1 200 OK\r\nContent-Type: \(info.contentType)\r\nAccept-Ranges: bytes\r\nContent-Length: \(info.totalLength)\r\nConnection: close\r\n\r\n"
            sendAndClose(header, on: connection)
            return
        }

        guard let requestedRange = Self.parseByteRange(header: rangeHeader, totalLength: info.totalLength) else {
            let header = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\((info.totalLength))\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            sendAndClose(header, on: connection)
            return
        }

        guard let provider = rangeDataProvider else {
            sendAndClose("HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", on: connection)
            return
        }

        let start = requestedRange.lowerBound
        let end = requestedRange.upperBound
        let chunkSize: Int64 = 512 * 1024
        let firstEnd = min(end, start + chunkSize)
        guard let firstChunk = try? await provider(infoHash, fileIndex, start..<firstEnd),
              Int64(firstChunk.count) == firstEnd - start else {
            sendAndClose("HTTP/1.1 504 Gateway Timeout\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", on: connection)
            return
        }
        let totalResponseBytes = end - start
        let statusLine = isPartial ? "HTTP/1.1 206 Partial Content" : "HTTP/1.1 200 OK"
        var header = "\(statusLine)\r\nContent-Type: \(info.contentType)\r\nAccept-Ranges: bytes\r\nContent-Length: \(totalResponseBytes)\r\n"
        if isPartial {
            header += "Content-Range: bytes \(start)-\(end - 1)/\(info.totalLength)\r\n"
        }
        header += "Connection: close\r\n\r\n"

        guard await sendData(Data(header.utf8), on: connection),
              await sendData(firstChunk, on: connection) else {
            connection.cancel()
            return
        }

        // Stream requested range in 512 KiB chunks to support full 200 OK & large Range requests safely.
        var cursor = firstEnd
        while cursor < end {
            let nextEnd = min(end, cursor + chunkSize)
            guard let data = try? await provider(infoHash, fileIndex, cursor..<nextEnd),
                  Int64(data.count) == nextEnd - cursor else {
                break
            }
            guard await sendData(data, on: connection) else {
                break
            }
            cursor = nextEnd
        }
        connection.cancel()
    }

    private func sendData(_ data: Data, on connection: NWConnection) async -> Bool {
        await withCheckedContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { error in
                continuation.resume(returning: error == nil)
            })
        }
    }

    private func sendAndClose(_ text: String, on connection: NWConnection) {
        connection.send(content: Data(text.utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    static func parseByteRange(header: String?, totalLength: Int64) -> Range<Int64>? {
        guard totalLength > 0 else { return nil }
        guard let header, let eq = header.firstIndex(of: "=") else {
            return 0..<totalLength
        }
        let spec = header[header.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        if spec.hasPrefix("-") {
            guard let suffixLen = Int64(spec.dropFirst()), suffixLen > 0 else { return nil }
            let start = max(0, totalLength - suffixLen)
            return start..<totalLength
        }
        let parts = spec.split(separator: "-", omittingEmptySubsequences: false)
        guard let startStr = parts.first, let start = Int64(startStr), start >= 0, start < totalLength else {
            return nil
        }
        let endInclusive: Int64
        if parts.count > 1, !parts[1].isEmpty {
            guard let parsedEnd = Int64(parts[1]), parsedEnd >= start else { return nil }
            endInclusive = min(parsedEnd, totalLength - 1)
        } else {
            endInclusive = totalLength - 1
        }
        return start..<(endInclusive + 1)
    }
}

// MARK: - Scheme A: Pure-Swift Local P2P BitTorrent Engine (BEP 3 + HTTP Tracker + Sequential Picker + Fast-Resume)

public actor PureSwiftTorrentEngine {
    private struct PeerEndpoint: Hashable, Sendable {
        let host: String
        let port: UInt16
    }

    private struct FastResumeRecord: Codable {
        let infoHashHex: String
        let completedPieces: [Int]
        let updatedAtMillis: Int64
    }

    private struct SavedTorrent: Codable {
        let source: ResourceLocation
        let displayName: String
        let episodeSort: String?
        let maxConnections: Int
    }

    private final class SessionBox {
        let infoHashHex: String
        let infoHash: Data
        let downloadDir: URL
        var name: String
        var metadata: TorrentMetadata?
        var request: SavedTorrent
        var fileIndex: Int?
        var completedPieces: Set<Int> = []
        var inFlightPieces: Set<Int> = []
        var priorityPieces: [Int] = []
        var generation: UInt64 = 0
        var state: TorrentSessionState = .resolvingMetadata
        var connectedPeers: Int = 0
        var discoveredPeers: Int = 0
        var downloadedBytes: Int64 = 0
        var downloadRate = TorrentDownloadRate()
        var streamURL: URL?
        var lastError: String?
        var workerTask: Task<Void, Never>?
        var storageFileURL: URL
        var lastResumeSave = Date.distantPast

        init(infoHashHex: String, infoHash: Data, name: String, downloadDir: URL, request: SavedTorrent) {
            self.infoHashHex = infoHashHex
            self.infoHash = infoHash
            self.name = name
            self.downloadDir = downloadDir
            self.request = request
            self.storageFileURL = downloadDir.appendingPathComponent("payload.bin")
        }

        func snapshot() -> TorrentSessionSnapshot {
            let primary = fileIndex.flatMap { metadata?.files[$0] }
            return TorrentSessionSnapshot(
                infoHashHex: infoHashHex,
                name: metadata?.name ?? name,
                primaryFileName: primary?.path ?? name,
                isNativeAVPlayerPlayable: primary?.isNativeAVPlayerPlayable ?? false,
                totalBytes: metadata?.totalLength ?? 0,
                downloadedBytes: downloadedBytes,
                downloadSpeedBytesPerSec: state == .downloading ? downloadRate.bytesPerSecond(at: ProcessInfo.processInfo.systemUptime) : 0,
                connectedPeers: connectedPeers,
                discoveredPeers: discoveredPeers,
                totalPieces: metadata?.pieceHashes.count ?? 0,
                completedPieces: completedPieces.count,
                state: state,
                streamURLString: streamURL?.absoluteString,
                lastError: lastError
            )
        }
    }

    private let httpClient: AniHTTPClient
    private let cacheDirectory: URL
    private let httpServer = LocalTorrentHTTPServer()
    private let peerID: Data
    private var sessions: [String: SessionBox] = [:]
    private var blockedIPRanges: [IPSequenceRange] = []
    private var didLoadSavedSessions = false
    private var isForeground = true

    public func updateBlockedIPRanges(_ ranges: [IPSequenceRange]) {
        blockedIPRanges = ranges
    }

    private func isPeerBlocked(_ ip: String) -> Bool {
        blockedIPRanges.contains { $0.contains(ip) }
    }

    private func isCurrent(_ box: SessionBox, generation: UInt64) -> Bool {
        !Task.isCancelled && sessions[box.infoHashHex] === box && box.generation == generation
    }

    private func finish(_ box: SessionBox, state: TorrentSessionState, message: String? = nil) {
        box.state = state
        box.connectedPeers = 0
        box.workerTask = nil
        if let message { box.lastError = AniL10n.string(forKey: message, fallback: "BitTorrent transfer failed.") }
        saveFastResume(for: box)
    }

    public init(
        httpClient: AniHTTPClient,
        cacheDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("AnimekoTorrents", isDirectory: true)
    ) {
        self.httpClient = httpClient
        self.cacheDirectory = cacheDirectory
        let suffix = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12))
        self.peerID = Data("-AN5000-\(suffix)".utf8)
    }

    public func setForeground(_ isForeground: Bool) {
        self.isForeground = isForeground
        guard !isForeground else { return }
        let active = sessions.values.filter { $0.state.isActive }.map(\.infoHashHex)
        for id in active {
            pause(infoHashHex: id)
        }
    }

    public func listSessions() -> [TorrentSessionSnapshot] {
        loadSavedSessions()
        return sessions.values.map { $0.snapshot() }.sorted { $0.name < $1.name }
    }

    func savedSession(infoHashHex: String) -> TorrentSessionSnapshot? {
        loadSavedSessions()
        return sessions[infoHashHex]?.snapshot()
    }

    private func prepareTorrentStart() async throws {
        guard isForeground else { throw URLError(.cancelled) }
        try Task.checkCancellation()
        loadSavedSessions()
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        await configureHTTPServerIfNeeded()
        guard isForeground else { throw URLError(.cancelled) }
        try Task.checkCancellation()
    }

    /// Adds a standalone transfer from a magnet link, an HTTP(S) metainfo URL or a Files document.
    public func importTorrent(from url: URL, maxConnections: Int) async throws -> TorrentSessionSnapshot {
        switch url.scheme?.lowercased() {
        case "file" where url.pathExtension.lowercased() == "torrent":
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: TorrentMetadata.maxTorrentFileBytes + 1) ?? Data()
            return try await importMetainfo(
                data, source: .localFile(path: "source.torrent", fileType: "torrent"), maxConnections: maxConnections
            )
        case "magnet":
            guard MagnetURI(uri: url.absoluteString) != nil else { throw URLError(.badURL) }
            return try await startTorrent(
                source: .magnetLink(uri: url.absoluteString), displayName: url.lastPathComponent,
                maxConnections: maxConnections, reuseExisting: true
            )
        case "http", "https":
            guard let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else {
                throw URLError(.badURL)
            }
            let data = try await httpClient.fetchDocument(from: url, maximumBytes: TorrentMetadata.maxTorrentFileBytes)
            return try await importMetainfo(data, source: .httpTorrentFile(url: url.absoluteString), maxConnections: maxConnections)
        default:
            throw URLError(.unsupportedURL)
        }
    }

    private func importMetainfo(_ data: Data, source: ResourceLocation, maxConnections: Int) async throws -> TorrentSessionSnapshot {
        let metadata = try TorrentMetadata.parse(torrentData: data)
        try await prepareTorrentStart()
        if let existing = sessions[metadata.infoHashHex] { return existing.snapshot() }
        let request = SavedTorrent(source: source, displayName: metadata.name, episodeSort: nil, maxConnections: maxConnections)
        let box = try makeOrUpdateSession(
            hash: metadata.infoHash, hex: metadata.infoHashHex, name: metadata.name,
            request: request, torrentData: data
        )
        return begin(box, metadata: metadata)
    }

    public func startTorrent(
        source: ResourceLocation,
        displayName: String,
        episodeSort: String? = nil,
        maxConnections: Int = 80,
        reuseExisting: Bool = false
    ) async throws -> TorrentSessionSnapshot {
        try await prepareTorrentStart()
        let request = SavedTorrent(
            source: source,
            displayName: displayName,
            episodeSort: episodeSort,
            maxConnections: maxConnections
        )

        switch source {
        case .httpTorrentFile(let urlStr):
            let res = try await httpClient.send(AniHTTPRequest(
                method: .get,
                pathOrURL: urlStr,
                requiresAuth: false,
                useAniServerFailover: false,
                attachInstallID: false
            ))
            guard res.isSuccess else {
                throw AniHTTPError.httpError(statusCode: res.statusCode, errorCode: nil, bodyPreview: "")
            }
            guard isForeground else { throw URLError(.cancelled) }
            try Task.checkCancellation()
            let meta = try TorrentMetadata.parse(torrentData: res.body)
            if reuseExisting, let existing = sessions[meta.infoHashHex] { return existing.snapshot() }
            let box = try makeOrUpdateSession(
                hash: meta.infoHash, hex: meta.infoHashHex, name: meta.name,
                request: request, torrentData: res.body
            )
            return begin(box, metadata: meta)

        case .magnetLink(let uri):
            guard let magnet = MagnetURI(uri: uri) else {
                throw AniHTTPError.invalidURL(uri)
            }
            if reuseExisting, let existing = sessions[magnet.infoHashHex] { return existing.snapshot() }
            let box = try makeOrUpdateSession(
                hash: magnet.infoHash,
                hex: magnet.infoHashHex,
                name: magnet.displayName ?? displayName,
                request: request
            )
            return begin(box, metadata: box.metadata ?? Self.loadMetadata(for: source, in: box.downloadDir))

        default:
            throw AniHTTPError.invalidURL(source.uri)
        }
    }

    /// Waits for a magnet or torrent session to resolve its streamable local HTTP URL (after BEP 5 DHT + BEP 9 metadata).
    public func waitForStreamURL(infoHashHex: String, timeoutSeconds: Double = 20) async -> TorrentSessionSnapshot? {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if Task.isCancelled { return nil }
            guard let box = sessions[infoHashHex] else { return nil }
            if box.streamURL != nil || !box.state.isActive || (box.metadata != nil && box.fileIndex == nil) {
                return box.snapshot()
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return sessions[infoHashHex]?.snapshot()
    }

    public func pause(infoHashHex: String) {
        guard let box = sessions[infoHashHex], box.state.isActive else { return }
        invalidateWorker(box)
        box.state = .paused
        saveFastResume(for: box)
    }

    public func resume(infoHashHex: String) async {
        loadSavedSessions()
        guard isForeground, let box = sessions[infoHashHex], box.state == .paused || box.state == .failed else { return }
        await configureHTTPServerIfNeeded()
        guard isForeground, sessions[infoHashHex] === box, !box.state.isActive else { return }
        _ = begin(box, metadata: box.metadata ?? Self.loadMetadata(for: box.request.source, in: box.downloadDir))
    }

    public func playableFiles(infoHashHex: String) -> [TorrentVideoFile] {
        guard let metadata = sessions[infoHashHex]?.metadata else { return [] }
        return metadata.files.enumerated().compactMap { index, file in
            guard file.isVideoFile, file.length > 0 else { return nil }
            return TorrentVideoFile(id: index, name: file.path)
        }
    }

    public func prepareStream(infoHashHex: String, fileIndex: Int? = nil) async throws -> URL? {
        loadSavedSessions()
        guard let box = sessions[infoHashHex], box.state == .completed || box.state.isActive,
              let metadata = box.metadata, let index = fileIndex ?? box.fileIndex,
              metadata.files.indices.contains(index), metadata.files[index].isVideoFile else { return nil }
        let ext = URL(fileURLWithPath: metadata.files[index].path).pathExtension.lowercased()
        await configureHTTPServerIfNeeded()
        let url = try await httpServer.streamURL(forInfoHashHex: infoHashHex, fileIndex: index, fileExtension: ext)
        guard sessions[infoHashHex] === box else { return nil }
        return url
    }

    public func remove(infoHashHex: String) {
        if let box = sessions.removeValue(forKey: infoHashHex) {
            invalidateWorker(box)
            try? FileManager.default.removeItem(at: box.downloadDir)
        }
    }

    private func makeOrUpdateSession(
        hash: Data, hex: String, name: String, request: SavedTorrent, torrentData: Data? = nil
    ) throws -> SessionBox {
        let dir = cacheDirectory.appendingPathComponent(hex, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let torrentData {
            try torrentData.write(to: dir.appendingPathComponent("source.torrent"), options: .atomic)
        }
        let manifest = try JSONEncoder().encode(request)
        try manifest.write(to: dir.appendingPathComponent("task.json"), options: .atomic)
        let box = sessions[hex] ?? SessionBox(infoHashHex: hex, infoHash: hash, name: name, downloadDir: dir, request: request)
        box.request = request
        sessions[hex] = box
        return box
    }

    private func invalidateWorker(_ box: SessionBox) {
        box.generation &+= 1
        box.inFlightPieces.removeAll()
        box.workerTask?.cancel()
        box.workerTask = nil
        box.connectedPeers = 0
    }

    private func begin(_ box: SessionBox, metadata: TorrentMetadata?) -> TorrentSessionSnapshot {
        if box.metadata != nil { saveFastResume(for: box) }
        invalidateWorker(box)
        box.lastError = nil
        box.discoveredPeers = 0
        box.streamURL = nil
        box.metadata = metadata
        box.fileIndex = metadata?.videoIndex(episodeSort: box.request.episodeSort)
        let key = box.infoHashHex
        let generation = box.generation
        let maxConnections = box.request.maxConnections
        if metadata != nil {
            loadFastResume(into: box)
            box.state = .connectingPeers
            box.workerTask = Task { [weak self] in
                await self?.runMetadataDownloadLoop(infoHashHex: key, generation: generation, maxConnections: maxConnections)
            }
        } else if case .magnetLink(let uri) = box.request.source, let magnet = MagnetURI(uri: uri) {
            box.state = .resolvingMetadata
            box.workerTask = Task { [weak self] in
                await self?.runMagnetDownloadLoop(infoHashHex: key, generation: generation, trackers: magnet.trackers, maxConnections: maxConnections)
            }
        } else {
            finish(box, state: .failed, message: "bt_source_missing")
        }
        return box.snapshot()
    }

    private static func loadMetadata(for source: ResourceLocation, in dir: URL) -> TorrentMetadata? {
        switch source {
        case .magnetLink(let uri):
            guard let magnet = MagnetURI(uri: uri),
                  let info = try? Data(contentsOf: dir.appendingPathComponent("metadata.info")) else { return nil }
            return try? TorrentMetadata.parseInfoDictionary(info, expectedInfoHash: magnet.infoHash, trackers: magnet.trackers)
        case .httpTorrentFile, .localFile(_, "torrent", _):
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("source.torrent")) else { return nil }
            return try? TorrentMetadata.parse(torrentData: data)
        default:
            return nil
        }
    }

    private func loadSavedSessions() {
        guard !didLoadSavedSessions else { return }
        didLoadSavedSessions = true
        let directories = (try? FileManager.default.contentsOfDirectory(
            at: cacheDirectory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )) ?? []
        for dir in directories {
            let hex = dir.lastPathComponent
            guard sessions[hex] == nil, let data = try? Data(contentsOf: dir.appendingPathComponent("task.json")),
                  let request = try? JSONDecoder().decode(SavedTorrent.self, from: data) else { continue }
            let metadata = Self.loadMetadata(for: request.source, in: dir)
            let magnet: MagnetURI?
            if case .magnetLink(let uri) = request.source { magnet = MagnetURI(uri: uri) } else { magnet = nil }
            guard (metadata?.infoHashHex ?? magnet?.infoHashHex) == hex,
                  let hash = metadata?.infoHash ?? magnet?.infoHash else { continue }
            let box = SessionBox(infoHashHex: hex, infoHash: hash, name: request.displayName, downloadDir: dir, request: request)
            box.metadata = metadata
            box.fileIndex = metadata?.videoIndex(episodeSort: request.episodeSort)
            loadFastResume(into: box)
            box.state = metadata.map { box.completedPieces.count == $0.pieceHashes.count } == true ? .completed : .paused
            sessions[hex] = box
        }
    }

    private func configureHTTPServerIfNeeded() async {
        await httpServer.configure(
            fileInfoProvider: { [weak self] hash, fileIndex in
                await self?.fileInfo(forInfoHashHex: hash, fileIndex: fileIndex)
            },
            rangeDataProvider: { [weak self] hash, fileIndex, range in
                guard let self else { throw URLError(.cancelled) }
                return try await self.readStreamRange(infoHashHex: hash, fileIndex: fileIndex, range: range)
            }
        )
    }

    private func fileInfo(forInfoHashHex hash: String, fileIndex: Int) -> (totalLength: Int64, contentType: String)? {
        guard let meta = sessions[hash]?.metadata, meta.files.indices.contains(fileIndex),
              meta.files[fileIndex].isVideoFile else { return nil }
        let file = meta.files[fileIndex]
        let ext = URL(fileURLWithPath: file.path).pathExtension.lowercased()
        let contentType: String
        switch ext {
        case "mp4", "m4v": contentType = "video/mp4"
        case "mov": contentType = "video/quicktime"
        case "mkv": contentType = "video/x-matroska"
        case "webm": contentType = "video/webm"
        default: contentType = "application/octet-stream"
        }
        return (file.length, contentType)
    }

    private func publishStream(for box: SessionBox, generation: UInt64) async throws {
        guard let meta = box.metadata, let index = box.fileIndex else { return }
        let ext = URL(fileURLWithPath: meta.files[index].path).pathExtension.lowercased()
        let url = try await httpServer.streamURL(forInfoHashHex: box.infoHashHex, fileIndex: index, fileExtension: ext)
        guard isCurrent(box, generation: generation) else { return }
        box.streamURL = url
    }

    /// Reads requested byte range for `LocalTorrentHTTPServer`, prioritizing missing pieces first.
    private func readStreamRange(infoHashHex: String, fileIndex: Int, range: Range<Int64>) async throws -> Data {
        guard let box = sessions[infoHashHex], let meta = box.metadata,
              meta.files.indices.contains(fileIndex), meta.files[fileIndex].isVideoFile,
              range.lowerBound >= 0, range.upperBound <= meta.files[fileIndex].length, !range.isEmpty else {
            throw URLError(.fileDoesNotExist)
        }
        let file = meta.files[fileIndex]
        let globalStart = file.offset + range.lowerBound
        let globalEnd = file.offset + range.upperBound
        let pieceLen = Int64(meta.pieceLength)
        let startPiece = Int(globalStart / pieceLen)
        let endPiece = Int((globalEnd - 1) / pieceLen)
        guard meta.pieceHashes.indices.contains(startPiece), meta.pieceHashes.indices.contains(endPiece) else {
            throw URLError(.cannotDecodeRawData)
        }
        let neededPieces = startPiece...endPiece

        box.priorityPieces = Array(neededPieces) + box.priorityPieces.filter { !neededPieces.contains($0) }

        let deadline = Date().addingTimeInterval(25)
        while Date() < deadline {
            try Task.checkCancellation()
            guard sessions[infoHashHex] === box else { throw URLError(.cancelled) }
            if neededPieces.allSatisfy({ box.completedPieces.contains($0) }) {
                let handle = try FileHandle(forReadingFrom: box.storageFileURL)
                defer { try? handle.close() }
                try handle.seek(toOffset: UInt64(globalStart))
                return try handle.read(upToCount: Int(range.count)) ?? Data()
            }
            guard box.state.isActive else { throw URLError(.resourceUnavailable) }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw URLError(.timedOut)
    }

    private func runMagnetDownloadLoop(infoHashHex: String, generation: UInt64, trackers: [String], maxConnections: Int) async {
        guard let box = sessions[infoHashHex], isCurrent(box, generation: generation) else { return }

        // Query HTTP trackers and BEP 5 Mainline DHT in parallel to discover peers.
        let infoHash = box.infoHash
        async let trackerPeersTask = queryHTTPTrackers(infoHash: infoHash, trackers: trackers)
        async let dhtPeersTask = queryMainlineDHTPeers(infoHash: infoHash)
        let (trackerPeers, dhtPeers) = await (trackerPeersTask, dhtPeersTask)

        guard isCurrent(box, generation: generation) else { return }
        let mergedPeers = Array(Set(trackerPeers + dhtPeers)).filter { !isPeerBlocked($0.host) }
        box.discoveredPeers = mergedPeers.count

        guard !mergedPeers.isEmpty else {
            finish(box, state: .failed, message: "bt_no_peers")
            return
        }

        // Resolve full torrent metadata via BEP 10 + BEP 9 (`ut_metadata`) over TCP.
        let resolved = await fetchMetadataViaBEP9(infoHash: box.infoHash, peers: mergedPeers)
        guard isCurrent(box, generation: generation) else { return }
        guard let rawInfoBytes = resolved,
              let meta = try? TorrentMetadata.parseInfoDictionary(
                  rawInfoBytes,
                  expectedInfoHash: box.infoHash,
                  trackers: trackers
              ) else {
            finish(box, state: .failed, message: "bt_metadata_unavailable")
            return
        }

        // Persist resolved metadata and transition seamlessly into P2P streaming loop.
        let metadataFile = box.downloadDir.appendingPathComponent("metadata.info")
        try? rawInfoBytes.write(to: metadataFile, options: .atomic)
        box.metadata = meta
        box.name = meta.name
        box.fileIndex = meta.videoIndex(episodeSort: box.request.episodeSort)
        loadFastResume(into: box)
        box.state = .connectingPeers
        await runMetadataDownloadLoop(infoHashHex: infoHashHex, generation: generation, maxConnections: maxConnections, seedPeers: mergedPeers)
    }

    private func runMetadataDownloadLoop(
        infoHashHex: String,
        generation: UInt64,
        maxConnections: Int,
        seedPeers: [PeerEndpoint] = []
    ) async {
        guard let box = sessions[infoHashHex], isCurrent(box, generation: generation), let meta = box.metadata else { return }
        do {
            if !FileManager.default.fileExists(atPath: box.storageFileURL.path) {
                FileManager.default.createFile(atPath: box.storageFileURL.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: box.storageFileURL)
            defer { try? handle.close() }
            try handle.truncate(atOffset: UInt64(meta.totalLength))
        } catch {
            finish(box, state: .failed, message: "bt_storage_failed")
            return
        }

        box.priorityPieces = []
        if let index = box.fileIndex {
            let file = meta.files[index]
            let pieceLen = Int64(meta.pieceLength)
            let first = Int(file.offset / pieceLen)
            let last = Int((file.offset + file.length - 1) / pieceLen)
            box.priorityPieces = Array(first...min(first + 2, last))
            if last > first + 2 { box.priorityPieces.append(last) }
            if last > first + 3 { box.priorityPieces.append(contentsOf: (first + 3)..<last) }
        }
        do {
            try await publishStream(for: box, generation: generation)
        } catch {
            guard isCurrent(box, generation: generation) else { return }
            finish(box, state: .failed, message: "bt_player_unavailable")
            return
        }
        guard isCurrent(box, generation: generation) else { return }
        if box.fileIndex == nil { box.lastError = AniL10n.string(forKey: "bt_file_ambiguous", fallback: "无法确定本集对应的视频文件，任务仍可下载。") }
        if box.completedPieces.count == meta.pieceHashes.count {
            finish(box, state: .completed)
            return
        }

        var allPeers = Set(seedPeers)
        if allPeers.count < 12 {
            async let trackerPeers = queryHTTPTrackers(infoHash: meta.infoHash, trackers: meta.trackers)
            async let dhtPeers = meta.isPrivate ? [] : queryMainlineDHTPeers(infoHash: meta.infoHash)
            let (tPeers, dPeers) = await (trackerPeers, dhtPeers)
            allPeers.formUnion(tPeers)
            allPeers.formUnion(dPeers)
        }
        guard isCurrent(box, generation: generation) else { return }
        let filteredPeers = Array(allPeers).filter { !isPeerBlocked($0.host) }
        box.discoveredPeers = filteredPeers.count
        let cappedPeers = Array(filteredPeers.prefix(min(max(maxConnections, 1), 12)))
        if cappedPeers.isEmpty {
            finish(box, state: .failed, message: "bt_no_peers")
            return
        }

        box.state = .downloading
        box.downloadRate.start(at: ProcessInfo.processInfo.systemUptime)
        let workers = cappedPeers.prefix(min(max(maxConnections, 1), 8))

        await withTaskGroup(of: Void.self) { group in
            for peer in workers {
                group.addTask { [weak self] in
                    await self?.runPeerWireWorker(infoHashHex: infoHashHex, generation: generation, peer: peer)
                }
            }
            for await _ in group {
                guard isCurrent(box, generation: generation) else {
                    group.cancelAll()
                    break
                }
                if box.completedPieces.count == meta.pieceHashes.count { group.cancelAll() }
            }
        }
        guard isCurrent(box, generation: generation) else { return }
        if box.completedPieces.count == meta.pieceHashes.count {
            finish(box, state: .completed)
        } else {
            finish(box, state: .failed, message: box.lastError == nil ? "bt_incomplete" : nil)
        }
    }

    // MARK: - BEP 5 Mainline DHT Peer Discovery (UDP KRPC)

    private struct DHTNodeEntry: Hashable, Sendable {
        let nodeID: Data
        let host: String
        let port: UInt16
    }

    private func queryMainlineDHTPeers(infoHash: Data) async -> [PeerEndpoint] {
        let bootstrapNodes: [(String, UInt16)] = [
            ("router.bittorrent.com", 6881),
            ("dht.transmissionbt.com", 6881),
            ("router.utorrent.com", 6881),
            ("dht.aelitis.com", 6881),
        ]
        var discoveredPeers = Set<PeerEndpoint>()
        var candidateNodes = Set<DHTNodeEntry>()
        var queried = Set<String>()

        // Hop 1: Query public bootstrap routers
        await withTaskGroup(of: ([PeerEndpoint], [DHTNodeEntry]).self) { group in
            for (host, port) in bootstrapNodes {
                queried.insert("\(host):\(port)")
                group.addTask {
                    await self.sendDHTGetPeers(host: host, port: port, infoHash: infoHash)
                }
            }
            for await (peers, nodes) in group {
                discoveredPeers.formUnion(peers)
                candidateNodes.formUnion(nodes)
            }
        }

        // Hop 2 & Hop 3: Iterative routing toward closest XOR-distance DHT nodes
        for _ in 0..<2 {
            if discoveredPeers.count >= 24 || Task.isCancelled { break }
            let nextBatch = candidateNodes
                .filter { !queried.contains("\($0.host):\($0.port)") }
                .sorted { Self.xorDistanceLess($0.nodeID, $1.nodeID, target: infoHash) }
                .prefix(12)
            if nextBatch.isEmpty { break }

            await withTaskGroup(of: ([PeerEndpoint], [DHTNodeEntry]).self) { group in
                for node in nextBatch {
                    queried.insert("\(node.host):\(node.port)")
                    group.addTask {
                        await self.sendDHTGetPeers(host: node.host, port: node.port, infoHash: infoHash)
                    }
                }
                for await (peers, nodes) in group {
                    discoveredPeers.formUnion(peers)
                    candidateNodes.formUnion(nodes)
                }
            }
        }

        return Array(discoveredPeers)
    }

    private func sendDHTGetPeers(host: String, port: UInt16, infoHash: Data) async -> ([PeerEndpoint], [DHTNodeEntry]) {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return ([], []) }
        let txID = Data([UInt8.random(in: 0...255), UInt8.random(in: 0...255)])
        let query: BencodeValue = .dictionary([
            "t": .bytes(txID),
            "y": .bytes(Data("q".utf8)),
            "q": .bytes(Data("get_peers".utf8)),
            "a": .dictionary([
                "id": .bytes(peerID),
                "info_hash": .bytes(infoHash),
            ]),
        ])
        let payload = BencodeCodec.encode(query)

        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .udp)
        defer { connection.cancel() }

        guard let responseData = await udpExchange(payload: payload, on: connection, timeoutSeconds: 2.2),
              let decoded = try? BencodeCodec.decode(responseData),
              let root = decoded.dictValue,
              let rDict = root["r"]?.dictValue else {
            return ([], [])
        }

        var peers: [PeerEndpoint] = []
        if let values = rDict["values"]?.listValue {
            for item in values {
                guard let raw = item.dataValue, raw.count == 6 else { continue }
                let b = [UInt8](raw)
                let ip = "\(b[0]).\(b[1]).\(b[2]).\(b[3])"
                let p = (UInt16(b[4]) << 8) | UInt16(b[5])
                if p > 0 { peers.append(PeerEndpoint(host: ip, port: p)) }
            }
        }

        var nodes: [DHTNodeEntry] = []
        if let compactNodes = rDict["nodes"]?.dataValue {
            let b = [UInt8](compactNodes)
            var idx = 0
            while idx + 26 <= b.count {
                let nid = Data(b[idx..<(idx + 20)])
                let ip = "\(b[idx + 20]).\(b[idx + 21]).\(b[idx + 22]).\(b[idx + 23])"
                let p = (UInt16(b[idx + 24]) << 8) | UInt16(b[idx + 25])
                if p > 0 { nodes.append(DHTNodeEntry(nodeID: nid, host: ip, port: p)) }
                idx += 26
            }
        }
        return (peers, nodes)
    }

    private func udpExchange(payload: Data, on connection: NWConnection, timeoutSeconds: Double) async -> Data? {
        await withCheckedContinuation { continuation in
            final class Gate: @unchecked Sendable {
                private let lock = NSLock()
                private var resumed = false
                func claim() -> Bool {
                    lock.lock(); defer { lock.unlock() }
                    if resumed { return false }
                    resumed = true
                    return true
                }
            }
            let gate = Gate()
            let queue = DispatchQueue(label: "org.animeko.bt.dht")
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: payload, completion: .contentProcessed { sendErr in
                        if sendErr != nil {
                            if gate.claim() { continuation.resume(returning: nil) }
                            return
                        }
                        connection.receiveMessage { data, _, _, _ in
                            if gate.claim() { continuation.resume(returning: data) }
                        }
                    })
                case .failed, .cancelled:
                    if gate.claim() { continuation.resume(returning: nil) }
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                if gate.claim() {
                    connection.cancel()
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private static func xorDistanceLess(_ a: Data, _ b: Data, target: Data) -> Bool {
        let count = min(a.count, min(b.count, target.count))
        for i in 0..<count {
            let da = a[i] ^ target[i]
            let db = b[i] ^ target[i]
            if da != db { return da < db }
        }
        return false
    }

    // MARK: - BEP 10 / BEP 9 (`ut_metadata`) Peer Metadata Exchange

    private func fetchMetadataViaBEP9(infoHash: Data, peers: [PeerEndpoint]) async -> Data? {
        let candidates = Array(peers.prefix(12))
        return await withTaskGroup(of: Data?.self) { group in
            for peer in candidates {
                group.addTask {
                    await self.requestMetadataFromSinglePeer(infoHash: infoHash, peer: peer)
                }
            }
            for await result in group {
                if let validInfo = result {
                    group.cancelAll()
                    return validInfo
                }
            }
            return nil
        }
    }

    private func requestMetadataFromSinglePeer(infoHash: Data, peer: PeerEndpoint) async -> Data? {
        guard let nwPort = NWEndpoint.Port(rawValue: peer.port) else { return nil }
        let connection = NWConnection(host: NWEndpoint.Host(peer.host), port: nwPort, using: .tcp)
        defer { connection.cancel() }

        guard await connectWithTimeout(connection, seconds: 5) else { return nil }

        // BEP 3 handshake with BEP 10 extension bit (reserved[5] = 0x10)
        var handshake = Data([19])
        handshake.append("BitTorrent protocol".data(using: .ascii)!)
        handshake.append(Data([0, 0, 0, 0, 0, 0x10, 0, 0]))
        handshake.append(infoHash)
        handshake.append(peerID)
        guard await sendAll(handshake, on: connection),
              let reply = await receiveExact(68, on: connection),
              reply.count == 68,
              reply.subdata(in: 28..<48) == infoHash,
              (reply[25] & 0x10) != 0 else {
            return nil
        }

        // Send BEP 10 extended handshake advertising local ut_metadata ID = 1
        let localExtID: UInt8 = 1
        let extHandshakeDict: BencodeValue = .dictionary([
            "m": .dictionary(["ut_metadata": .integer(Int64(localExtID))]),
        ])
        let extHandshakeBody = BencodeCodec.encode(extHandshakeDict)
        var extMsg = Data()
        extMsg.appendBigEndian(UInt32(2 + extHandshakeBody.count))
        extMsg.append(20) // extended message ID
        extMsg.append(0)  // extended handshake ID
        extMsg.append(extHandshakeBody)
        guard await sendAll(extMsg, on: connection) else { return nil }

        var peerUtMetadataID: UInt8?
        var metadataSize = 0
        var totalPieces = 0
        var pieces: [Int: Data] = [:]
        var didRequestPieces = false

        for _ in 0..<64 {
            if Task.isCancelled { return nil }
            guard let lenData = await receiveExact(4, on: connection) else { return nil }
            let msgLen = Int(lenData.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian })
            if msgLen == 0 { continue }
            guard msgLen <= 512 * 1024, let payload = await receiveExact(msgLen, on: connection) else { return nil }
            guard payload.count >= 2, payload[0] == 20 else { continue }

            let extID = payload[1]
            let body = payload.subdata(in: 2..<payload.count)

            if extID == 0 {
                guard let decoded = try? BencodeCodec.decode(body),
                      let dict = decoded.dictValue,
                      let mDict = dict["m"]?.dictValue,
                      let utID = mDict["ut_metadata"]?.intValue,
                      utID > 0 && utID <= 255,
                      let size = dict["metadata_size"]?.intValue,
                      size > 0 && size <= 16 * 1024 * 1024 else {
                    return nil
                }
                peerUtMetadataID = UInt8(utID)
                metadataSize = Int(size)
                totalPieces = (metadataSize + 16_383) / 16_384

                if !didRequestPieces, let targetExtID = peerUtMetadataID {
                    didRequestPieces = true
                    for pieceIdx in 0..<totalPieces {
                        let reqBody = BencodeCodec.encode(.dictionary([
                            "msg_type": .integer(0),
                            "piece": .integer(Int64(pieceIdx)),
                        ]))
                        var frame = Data()
                        frame.appendBigEndian(UInt32(2 + reqBody.count))
                        frame.append(20)
                        frame.append(targetExtID)
                        frame.append(reqBody)
                        guard await sendAll(frame, on: connection) else { return nil }
                    }
                }
            } else if extID == localExtID {
                guard let (headerVal, endOffset) = try? BencodeCodec.decodeWithEndOffset(body),
                      let header = headerVal.dictValue,
                      let msgType = header["msg_type"]?.intValue else {
                    continue
                }
                if msgType == 2 { return nil } // reject
                guard msgType == 1,
                      let pieceIdx = header["piece"]?.intValue,
                      endOffset <= body.count else {
                    continue
                }
                pieces[Int(pieceIdx)] = body.subdata(in: endOffset..<body.count)
                if totalPieces > 0 && pieces.count == totalPieces {
                    var assembled = Data(capacity: metadataSize)
                    for i in 0..<totalPieces {
                        guard let chunk = pieces[i] else { return nil }
                        assembled.append(chunk)
                    }
                    if assembled.count > metadataSize {
                        assembled = assembled.prefix(metadataSize)
                    }
                    let digest = Data(Insecure.SHA1.hash(data: assembled))
                    return digest == infoHash ? assembled : nil
                }
            }
        }
        return nil
    }

    private func queryHTTPTrackers(infoHash: Data, trackers: [String]) async -> [PeerEndpoint] {
        var found: Set<PeerEndpoint> = []
        let escapedHash = percentEncodeRawBytes(infoHash)
        let escapedPeer = percentEncodeRawBytes(peerID)

        for tracker in trackers where tracker.hasPrefix("http://") || tracker.hasPrefix("https://") {
            let sep = tracker.contains("?") ? "&" : "?"
            let urlStr = "\(tracker)\(sep)info_hash=\(escapedHash)&peer_id=\(escapedPeer)&port=6881&uploaded=0&downloaded=0&left=1&compact=1&numwant=50"
            guard let res = try? await httpClient.send(AniHTTPRequest(
                method: .get,
                pathOrURL: urlStr,
                requiresAuth: false,
                useAniServerFailover: false,
                attachInstallID: false,
                timeout: 8
            )), res.isSuccess,
                  let decoded = try? BencodeCodec.decode(res.body),
                  let dict = decoded.dictValue else {
                continue
            }
            if let compact = dict["peers"]?.dataValue {
                let bytes = [UInt8](compact)
                var i = 0
                while i + 6 <= bytes.count {
                    let ip = "\(bytes[i]).\(bytes[i+1]).\(bytes[i+2]).\(bytes[i+3])"
                    let port = (UInt16(bytes[i+4]) << 8) | UInt16(bytes[i+5])
                    if port > 0 { found.insert(PeerEndpoint(host: ip, port: port)) }
                    i += 6
                }
            } else if let list = dict["peers"]?.listValue {
                for entry in list {
                    if let d = entry.dictValue,
                       let ip = d["ip"]?.stringValue,
                       let port = d["port"]?.intValue, port > 0, port <= 65535 {
                        found.insert(PeerEndpoint(host: ip, port: UInt16(port)))
                    }
                }
            }
            if found.count >= 40 { break }
        }
        return Array(found)
    }

    /// Connects to a single BEP 3 peer over TCP (`NWConnection`) and pulls prioritized pieces.
    private func runPeerWireWorker(infoHashHex: String, generation: UInt64, peer: PeerEndpoint) async {
        guard let box = sessions[infoHashHex], let meta = box.metadata,
              isCurrent(box, generation: generation),
              let nwPort = NWEndpoint.Port(rawValue: peer.port) else { return }

        let connection = NWConnection(host: NWEndpoint.Host(peer.host), port: nwPort, using: .tcp)
        defer { connection.cancel() }

        let connected = await connectWithTimeout(connection, seconds: 6)
        guard connected else { return }

        // Send BEP 3 handshake
        var handshake = Data([19])
        handshake.append("BitTorrent protocol".data(using: .ascii)!)
        handshake.append(Data([0, 0, 0, 0, 0, 0x10, 0, 0])) // BEP 10 extension bit
        handshake.append(meta.infoHash)
        handshake.append(peerID)
        guard await sendAll(handshake, on: connection),
              let reply = await receiveExact(68, on: connection),
              reply.count == 68,
              reply.subdata(in: 28..<48) == meta.infoHash else {
            return
        }
        guard isCurrent(box, generation: generation) else { return }
        box.connectedPeers += 1
        defer {
            if sessions[infoHashHex] === box, box.generation == generation {
                box.connectedPeers = max(0, box.connectedPeers - 1)
            }
        }

        // Send Interested (length=1, id=2)
        _ = await sendAll(Data([0, 0, 0, 1, 2]), on: connection)

        var peerChoking = true
        while isCurrent(box, generation: generation) {
            if !peerChoking {
                guard let pieceIndex = leaseNextPiece(in: box, totalPieces: meta.pieceHashes.count) else {
                    break
                }
                let pieceSize = pieceLength(for: pieceIndex, meta: meta)
                let piece = await downloadPiece(index: pieceIndex, length: pieceSize, on: connection)
                guard isCurrent(box, generation: generation) else { return }
                box.inFlightPieces.remove(pieceIndex)
                guard let piece, Data(Insecure.SHA1.hash(data: piece)) == meta.pieceHashes[pieceIndex] else { break }
                guard commitPiece(index: pieceIndex, data: piece, into: box, meta: meta) else { break }
                continue
            }

            guard let lenData = await receiveExact(4, on: connection) else { break }
            let msgLen = Int(lenData.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian })
            if msgLen == 0 { continue }
            guard msgLen <= 4 * 1024 * 1024, let payload = await receiveExact(msgLen, on: connection) else { break }
            let msgID = payload[0]
            if msgID == 1 {
                peerChoking = false
            } else if msgID == 0 {
                peerChoking = true
            }
        }
    }

    private func downloadPiece(index: Int, length: Int, on connection: NWConnection) async -> Data? {
        let blockSize = 16 * 1024
        var buffer = Data(count: length)
        var offset = 0
        while offset < length {
            let chunk = min(blockSize, length - offset)
            var req = Data([0, 0, 0, 13, 6]) // length=13, id=6 (request)
            req.appendBigEndian(UInt32(index))
            req.appendBigEndian(UInt32(offset))
            req.appendBigEndian(UInt32(chunk))
            guard await sendAll(req, on: connection) else { return nil }

            // Wait for matching piece message (id=7)
            var receivedBlock = false
            for _ in 0..<8 {
                guard let lenData = await receiveExact(4, on: connection) else { return nil }
                let msgLen = Int(lenData.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian })
                if msgLen == 0 { continue }
                guard msgLen <= 256 * 1024, let payload = await receiveExact(msgLen, on: connection) else { return nil }
                if payload[0] == 7, payload.count >= 9 {
                    let pIdx = Int(payload.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 1, as: UInt32.self).bigEndian })
                    let pBegin = Int(payload.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 5, as: UInt32.self).bigEndian })
                    if pIdx == index && pBegin == offset {
                        guard payload.count - 9 == chunk else { return nil }
                        let blockData = payload.subdata(in: 9..<payload.count)
                        buffer.replaceSubrange(offset..<(offset + blockData.count), with: blockData)
                        receivedBlock = true
                        break
                    }
                }
            }
            guard receivedBlock else { return nil }
            offset += chunk
        }
        return buffer
    }

    private func leaseNextPiece(in box: SessionBox, totalPieces: Int) -> Int? {
        let candidate = box.priorityPieces.first(where: { !box.completedPieces.contains($0) && !box.inFlightPieces.contains($0) })
            ?? (0..<totalPieces).first(where: { !box.completedPieces.contains($0) && !box.inFlightPieces.contains($0) })
        if let candidate {
            box.inFlightPieces.insert(candidate)
        }
        return candidate
    }

    private func pieceLength(for index: Int, meta: TorrentMetadata) -> Int {
        if index < meta.pieceHashes.count - 1 {
            return meta.pieceLength
        }
        let remainder = Int(meta.totalLength % Int64(meta.pieceLength))
        return remainder == 0 ? meta.pieceLength : remainder
    }

    private func commitPiece(index: Int, data: Data, into box: SessionBox, meta: TorrentMetadata) -> Bool {
        let byteOffset = UInt64(index) * UInt64(meta.pieceLength)
        do {
            let fh = try FileHandle(forWritingTo: box.storageFileURL)
            defer { try? fh.close() }
            try fh.seek(toOffset: byteOffset)
            try fh.write(contentsOf: data)
            try fh.synchronize()
            if box.completedPieces.insert(index).inserted {
                box.downloadedBytes += Int64(data.count)
                box.downloadRate.record(bytes: Int64(data.count), at: ProcessInfo.processInfo.systemUptime)
            }
            if Date().timeIntervalSince(box.lastResumeSave) >= 5 { saveFastResume(for: box) }
            return true
        } catch {
            box.lastError = "本地写入失败：\(error.localizedDescription)"
            return false
        }
    }

    private func saveFastResume(for box: SessionBox) {
        guard box.metadata != nil else { return }
        let resumeURL = box.downloadDir.appendingPathComponent("fastresume.json")
        let rec = FastResumeRecord(
            infoHashHex: box.infoHashHex,
            completedPieces: Array(box.completedPieces).sorted(),
            updatedAtMillis: Int64(Date().timeIntervalSince1970 * 1000)
        )
        if let data = try? JSONEncoder().encode(rec),
           (try? data.write(to: resumeURL, options: .atomic)) != nil {
            box.lastResumeSave = Date()
        }
    }

    private func loadFastResume(into box: SessionBox) {
        box.completedPieces = []
        box.downloadedBytes = 0
        let resumeURL = box.downloadDir.appendingPathComponent("fastresume.json")
        guard let meta = box.metadata,
              let attrs = try? FileManager.default.attributesOfItem(atPath: box.storageFileURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.int64Value,
              fileSize >= meta.totalLength,
              let data = try? Data(contentsOf: resumeURL),
              let rec = try? JSONDecoder().decode(FastResumeRecord.self, from: data),
              rec.infoHashHex == box.infoHashHex else { return }
        box.completedPieces = Set(rec.completedPieces.filter { meta.pieceHashes.indices.contains($0) })
        box.downloadedBytes = box.completedPieces.reduce(0) { $0 + Int64(pieceLength(for: $1, meta: meta)) }
    }

    private func percentEncodeRawBytes(_ data: Data) -> String {
        data.map { String(format: "%%%02X", $0) }.joined()
    }

    private func connectWithTimeout(_ connection: NWConnection, seconds: Double) async -> Bool {
        await withCheckedContinuation { continuation in
            final class Gate: @unchecked Sendable {
                private let lock = NSLock()
                private var resumed = false
                func claim() -> Bool {
                    lock.lock(); defer { lock.unlock() }
                    if resumed { return false }
                    resumed = true
                    return true
                }
            }
            let gate = Gate()
            let queue = DispatchQueue(label: "org.animeko.bt.peer")
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if gate.claim() { continuation.resume(returning: true) }
                case .failed, .cancelled:
                    if gate.claim() { continuation.resume(returning: false) }
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + seconds) {
                if gate.claim() {
                    connection.cancel()
                    continuation.resume(returning: false)
                }
            }
        }
    }

    private func sendAll(_ data: Data, on connection: NWConnection) async -> Bool {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                connection.send(content: data, completion: .contentProcessed { error in
                    continuation.resume(returning: error == nil)
                })
            }
        } onCancel: {
            connection.cancel()
        }
    }

    private func receiveExact(_ count: Int, on connection: NWConnection) async -> Data? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let deadline = Task.detached {
                    do {
                        try await Task.sleep(for: .seconds(12))
                        connection.cancel()
                    } catch {}
                }
                connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                    deadline.cancel()
                    continuation.resume(returning: error == nil && data?.count == count ? data : nil)
                }
            }
        } onCancel: {
            connection.cancel()
        }
    }
}

private extension Data {
    mutating func appendBigEndian(_ value: UInt32) {
        var be = value.bigEndian
        Swift.withUnsafeBytes(of: &be) { append(contentsOf: $0) }
    }
}
