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

    private static func parseValue(bytes: [UInt8], cursor: inout Int) throws -> BencodeValue {
        guard cursor < bytes.count else { throw BencodeError.unexpectedEndOfData }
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
                items.append(try parseValue(bytes: bytes, cursor: &cursor))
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
                dict[key] = try parseValue(bytes: bytes, cursor: &cursor)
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
        guard cursor + length <= bytes.count else { throw BencodeError.unexpectedEndOfData }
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
    public let infoHash: Data
    public let infoHashHex: String
    public let name: String
    public let pieceLength: Int
    public let pieceHashes: [Data]
    public let totalLength: Int64
    public let files: [TorrentFileDescriptor]
    public let trackers: [String]

    public var primaryVideoFile: TorrentFileDescriptor {
        files.filter(\.isVideoFile).max(by: { $0.length < $1.length }) ?? files[0]
    }

    public static func parse(torrentData: Data) throws -> TorrentMetadata {
        let (root, rawInfo) = try BencodeCodec.decodeTorrentWithRawInfo(torrentData)
        guard let rootDict = root.dictValue,
              let infoVal = rootDict["info"],
              let infoDict = infoVal.dictValue,
              let pieceLen = infoDict["piece length"]?.intValue,
              let piecesBlob = infoDict["pieces"]?.dataValue else {
            throw BencodeError.invalidSyntax(0)
        }
        let infoBytes = rawInfo ?? BencodeCodec.encode(infoVal)
        let hash = Data(Insecure.SHA1.hash(data: infoBytes))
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
                      let len = fd["length"]?.intValue,
                      let pathParts = fd["path"]?.listValue else { continue }
                let relPath = pathParts.compactMap(\.stringValue).joined(separator: "/")
                files.append(TorrentFileDescriptor(path: relPath, offset: runningOffset, length: len))
                runningOffset += len
            }
        } else if let singleLen = infoDict["length"]?.intValue {
            files.append(TorrentFileDescriptor(path: name, offset: 0, length: singleLen))
            runningOffset = singleLen
        }
        if files.isEmpty {
            files.append(TorrentFileDescriptor(path: name, offset: 0, length: 0))
        }

        var trackers: [String] = []
        if let announce = rootDict["announce"]?.stringValue { trackers.append(announce) }
        if let announceList = rootDict["announce-list"]?.listValue {
            for tier in announceList {
                for item in tier.listValue ?? [] {
                    if let s = item.stringValue { trackers.append(s) }
                }
            }
        }
        trackers = Array(Set(trackers + MagnetURI.defaultPublicTrackers))

        return TorrentMetadata(
            infoHash: hash,
            infoHashHex: hex,
            name: name,
            pieceLength: Int(pieceLen),
            pieceHashes: hashes,
            totalLength: runningOffset,
            files: files,
            trackers: trackers
        )
    }
}

// MARK: - Pluggable Engine Snapshot & External Player Bridge

public enum TorrentSessionState: String, Codable, Equatable, Sendable {
    case resolvingMetadata = "解析元数据"
    case connectingPeers = "连接节点"
    case downloading = "下载中"
    case completed = "已完成"
    case paused = "已暂停"
    case failed = "失败"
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
    public let totalPieces: Int
    public let completedPieces: Int
    public let state: TorrentSessionState
    public let streamURLString: String?
    public let lastError: String?

    public var id: String { infoHashHex }
    public var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(downloadedBytes) / Double(totalBytes)))
    }
}

/// Generates external iOS player deep-link URLs (Infuse, VLC, nPlayer) for MKV/ASS torrents.
public enum ExternalVideoPlayerLinks {
    public static func infuseURL(for streamURL: URL) -> URL? {
        let encoded = streamURL.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? streamURL.absoluteString
        return URL(string: "infuse://x-callback-url/play?url=\(encoded)")
    }

    public static func vlcURL(for streamURL: URL) -> URL? {
        let encoded = streamURL.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? streamURL.absoluteString
        return URL(string: "vlc-x-callback://x-callback-url/stream?url=\(encoded)")
    }
}

// MARK: - Local 127.0.0.1 HTTP Range Server for Sequential Torrent Streaming

public actor LocalTorrentHTTPServer {
    public typealias RangeDataProvider = @Sendable (_ infoHashHex: String, _ range: Range<Int64>) async throws -> (data: Data, totalLength: Int64, contentType: String)
    public typealias FileInfoProvider = @Sendable (_ infoHashHex: String) async -> (totalLength: Int64, contentType: String)?

    private var listener: NWListener?
    private var port: UInt16?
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

    public func streamURL(forInfoHashHex hash: String, fileExtension: String) async throws -> URL {
        let port = try await start()
        return URL(string: "http://127.0.0.1:\(port)/torrent/\(hash)/video.\(fileExtension)")!
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: DispatchQueue(label: "org.animeko.bt-http.conn"))
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self, let data, let text = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }
            Task {
                await self.respond(rawRequest: text, on: connection)
            }
        }
    }

    private func respond(rawRequest: String, on connection: NWConnection) async {
        let lines = rawRequest.components(separatedBy: "\r\n")
        let firstParts = (lines.first ?? "").split(separator: " ")
        let method = firstParts.first.map(String.init) ?? "GET"
        let path = firstParts.dropFirst().first.map(String.init) ?? "/"

        let pathSegments = path.split(separator: "/").map(String.init)
        guard pathSegments.count >= 2, pathSegments[0] == "torrent" else {
            sendAndClose("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", on: connection)
            return
        }
        let infoHash = pathSegments[1]
        guard let info = await fileInfoProvider?(infoHash), info.totalLength > 0 else {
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
        let totalResponseBytes = end - start
        let statusLine = isPartial ? "HTTP/1.1 206 Partial Content" : "HTTP/1.1 200 OK"
        var header = "\(statusLine)\r\nContent-Type: \(info.contentType)\r\nAccept-Ranges: bytes\r\nContent-Length: \(totalResponseBytes)\r\n"
        if isPartial {
            header += "Content-Range: bytes \(start)-\(end - 1)/\(info.totalLength)\r\n"
        }
        header += "Connection: close\r\n\r\n"

        guard await sendData(Data(header.utf8), on: connection) else {
            connection.cancel()
            return
        }

        // Stream requested range in 512 KiB chunks to support full 200 OK & large Range requests safely.
        let chunkSize: Int64 = 512 * 1024
        var cursor = start
        while cursor < end {
            let nextEnd = min(end, cursor + chunkSize)
            guard let result = try? await provider(infoHash, cursor..<nextEnd), !result.data.isEmpty else {
                break
            }
            guard await sendData(result.data, on: connection) else {
                break
            }
            cursor += Int64(result.data.count)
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

    private static func parseByteRange(header: String?, totalLength: Int64) -> Range<Int64>? {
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

    private final class SessionBox {
        let infoHashHex: String
        let infoHash: Data
        let downloadDir: URL
        var name: String
        var metadata: TorrentMetadata?
        var completedPieces: Set<Int> = []
        var inFlightPieces: [Int: Date] = [:]
        var priorityPieces: [Int] = []
        var generation: UInt64 = 0
        var state: TorrentSessionState = .resolvingMetadata
        var connectedPeers: Int = 0
        var downloadedBytes: Int64 = 0
        var speedBytesPerSec: Int64 = 0
        var streamURL: URL?
        var lastError: String?
        var workerTask: Task<Void, Never>?
        var storageFileURL: URL

        init(infoHashHex: String, infoHash: Data, name: String, downloadDir: URL) {
            self.infoHashHex = infoHashHex
            self.infoHash = infoHash
            self.name = name
            self.downloadDir = downloadDir
            self.storageFileURL = downloadDir.appendingPathComponent("\(infoHashHex).bin")
        }

        func snapshot() -> TorrentSessionSnapshot {
            let primary = metadata?.primaryVideoFile
            return TorrentSessionSnapshot(
                infoHashHex: infoHashHex,
                name: metadata?.name ?? name,
                primaryFileName: primary?.path ?? name,
                isNativeAVPlayerPlayable: primary?.isNativeAVPlayerPlayable ?? false,
                totalBytes: metadata?.totalLength ?? 0,
                downloadedBytes: downloadedBytes,
                downloadSpeedBytesPerSec: speedBytesPerSec,
                connectedPeers: connectedPeers,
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
    private var onActiveCountChanged: (@MainActor @Sendable (Int) -> Void)?

    public func updateBlockedIPRanges(_ ranges: [IPSequenceRange]) {
        blockedIPRanges = ranges
    }

    private func isPeerBlocked(_ ip: String) -> Bool {
        blockedIPRanges.contains { $0.contains(ip) }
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

    public func setActiveCountHandler(_ handler: @escaping @MainActor @Sendable (Int) -> Void) {
        onActiveCountChanged = handler
    }

    public func listSessions() -> [TorrentSessionSnapshot] {
        sessions.values.map { $0.snapshot() }.sorted { $0.name < $1.name }
    }

    public func startTorrent(
        source: ResourceLocation,
        displayName: String,
        maxConnections: Int = 80
    ) async throws -> TorrentSessionSnapshot {
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        await configureHTTPServerIfNeeded()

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
            let meta = try TorrentMetadata.parse(torrentData: res.body)
            return try await startWithMetadata(meta, maxConnections: maxConnections)

        case .magnetLink(let uri):
            guard let magnet = MagnetURI(uri: uri) else {
                throw AniHTTPError.invalidURL(uri)
            }
            let box = sessions[magnet.infoHashHex] ?? SessionBox(
                infoHashHex: magnet.infoHashHex,
                infoHash: magnet.infoHash,
                name: magnet.displayName ?? displayName,
                downloadDir: cacheDirectory.appendingPathComponent(magnet.infoHashHex, isDirectory: true)
            )
            sessions[magnet.infoHashHex] = box
            box.state = .connectingPeers
            notifyActiveCount()

            box.workerTask?.cancel()
            box.workerTask = Task { [weak self] in
                await self?.runMagnetDownloadLoop(infoHashHex: magnet.infoHashHex, trackers: magnet.trackers, maxConnections: maxConnections)
            }
            return box.snapshot()

        default:
            throw AniHTTPError.invalidURL(source.uri)
        }
    }

    public func pause(infoHashHex: String) {
        guard let box = sessions[infoHashHex] else { return }
        box.generation &+= 1
        box.inFlightPieces.removeAll()
        box.workerTask?.cancel()
        box.workerTask = nil
        box.connectedPeers = 0
        box.speedBytesPerSec = 0
        box.state = .paused
        saveFastResume(for: box)
        notifyActiveCount()
    }

    public func remove(infoHashHex: String) {
        if let box = sessions.removeValue(forKey: infoHashHex) {
            box.generation &+= 1
            box.inFlightPieces.removeAll()
            box.workerTask?.cancel()
            try? FileManager.default.removeItem(at: box.downloadDir)
        }
        notifyActiveCount()
    }

    private func startWithMetadata(_ meta: TorrentMetadata, maxConnections: Int) async throws -> TorrentSessionSnapshot {
        let dir = cacheDirectory.appendingPathComponent(meta.infoHashHex, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let box = sessions[meta.infoHashHex] ?? SessionBox(
            infoHashHex: meta.infoHashHex,
            infoHash: meta.infoHash,
            name: meta.name,
            downloadDir: dir
        )
        box.metadata = meta
        box.storageFileURL = dir.appendingPathComponent("payload.bin")
        loadFastResume(into: box)

        let ext = URL(fileURLWithPath: meta.primaryVideoFile.path).pathExtension.lowercased()
        box.streamURL = try await httpServer.streamURL(forInfoHashHex: meta.infoHashHex, fileExtension: ext.isEmpty ? "mp4" : ext)
        box.state = .connectingPeers
        sessions[meta.infoHashHex] = box
        notifyActiveCount()

        box.generation &+= 1
        box.inFlightPieces.removeAll()
        box.workerTask?.cancel()
        box.workerTask = Task { [weak self] in
            await self?.runMetadataDownloadLoop(infoHashHex: meta.infoHashHex, maxConnections: maxConnections)
        }
        return box.snapshot()
    }

    private func configureHTTPServerIfNeeded() async {
        await httpServer.configure(
            fileInfoProvider: { [weak self] hash in
                await self?.fileInfo(forInfoHashHex: hash)
            },
            rangeDataProvider: { [weak self] hash, range in
                guard let self else { throw URLError(.cancelled) }
                return try await self.readStreamRange(infoHashHex: hash, range: range)
            }
        )
    }

    private func fileInfo(forInfoHashHex hash: String) -> (totalLength: Int64, contentType: String)? {
        guard let box = sessions[hash], let meta = box.metadata else { return nil }
        let primary = meta.primaryVideoFile
        let ext = URL(fileURLWithPath: primary.path).pathExtension.lowercased()
        let contentType: String
        switch ext {
        case "mp4", "m4v": contentType = "video/mp4"
        case "mov": contentType = "video/quicktime"
        case "mkv": contentType = "video/x-matroska"
        case "webm": contentType = "video/webm"
        default: contentType = "application/octet-stream"
        }
        return (primary.length, contentType)
    }

    /// Reads requested byte range for `LocalTorrentHTTPServer`, prioritizing missing pieces first.
    private func readStreamRange(infoHashHex: String, range: Range<Int64>) async throws -> (data: Data, totalLength: Int64, contentType: String) {
        guard let box = sessions[infoHashHex], let meta = box.metadata else {
            throw URLError(.fileDoesNotExist)
        }
        let primary = meta.primaryVideoFile
        let globalStart = primary.offset + range.lowerBound
        let globalEnd = primary.offset + range.upperBound
        let pieceLen = Int64(max(meta.pieceLength, 1))
        let startPiece = Int(globalStart / pieceLen)
        let endPiece = Int(max(globalStart, globalEnd - 1) / pieceLen)
        let neededPieces = Array(startPiece...min(endPiece, max(meta.pieceHashes.count - 1, 0)))

        // Boost sequential priority for AVPlayer's requested range
        box.priorityPieces = neededPieces + box.priorityPieces.filter { !neededPieces.contains($0) }

        // Wait up to 25 seconds for requested pieces to land on disk
        let deadline = Date().addingTimeInterval(25)
        while Date() < deadline {
            try Task.checkCancellation()
            if neededPieces.allSatisfy({ box.completedPieces.contains($0) }) {
                let handle = try FileHandle(forReadingFrom: box.storageFileURL)
                defer { try? handle.close() }
                try handle.seek(toOffset: UInt64(globalStart))
                let data = handle.readData(ofLength: Int(range.upperBound - range.lowerBound))
                let info = fileInfo(forInfoHashHex: infoHashHex)!
                return (data, info.totalLength, info.contentType)
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw URLError(.timedOut)
    }

    private func runMagnetDownloadLoop(infoHashHex: String, trackers: [String], maxConnections: Int) async {
        guard let box = sessions[infoHashHex] else { return }
        let peers = await queryHTTPTrackers(infoHash: box.infoHash, trackers: trackers)
            .filter { !isPeerBlocked($0.host) }
        box.connectedPeers = min(peers.count, maxConnections)
        box.state = .failed
        if peers.isEmpty {
            box.lastError = "未发现可用 HTTP Tracker 节点（建议在设置中配置 PikPak 云播或切换 .torrent 源）"
        } else {
            box.lastError = "磁力链接需元数据支持，建议启用 PikPak 云播或选择 .torrent 种子"
        }
        notifyActiveCount()
    }

    private func runMetadataDownloadLoop(infoHashHex: String, maxConnections: Int) async {
        guard let box = sessions[infoHashHex], let meta = box.metadata else { return }

        // Prepare sparse storage file using standard POSIX I/O (no mmap to protect iOS Jetsam limits)
        if !FileManager.default.fileExists(atPath: box.storageFileURL.path) {
            FileManager.default.createFile(atPath: box.storageFileURL.path, contents: nil)
        }
        if let fh = try? FileHandle(forWritingTo: box.storageFileURL) {
            try? fh.truncate(atOffset: UInt64(meta.totalLength))
            try? fh.close()
        }

        // Seed sequential priority: first 3 pieces + last piece (MP4 moov atom) + ascending order
        let primary = meta.primaryVideoFile
        let pieceLen = Int64(max(meta.pieceLength, 1))
        let firstPiece = Int(primary.offset / pieceLen)
        let lastPiece = Int(max(primary.offset, primary.offset + primary.length - 1) / pieceLen)
        var initialOrder: [Int] = []
        for p in firstPiece...min(firstPiece + 2, lastPiece) { initialOrder.append(p) }
        if !initialOrder.contains(lastPiece) { initialOrder.append(lastPiece) }
        for p in firstPiece...lastPiece where !initialOrder.contains(p) { initialOrder.append(p) }
        box.priorityPieces = initialOrder

        let peers = await queryHTTPTrackers(infoHash: meta.infoHash, trackers: meta.trackers)
            .filter { !isPeerBlocked($0.host) }
        let cappedPeers = Array(peers.prefix(min(max(maxConnections, 1), 12)))
        if cappedPeers.isEmpty {
            box.state = .failed
            box.lastError = "Tracker 未返回活跃节点"
            notifyActiveCount()
            return
        }

        box.state = .downloading
        box.connectedPeers = cappedPeers.count
        var lastFastResumeSave = Date()

        await withTaskGroup(of: Void.self) { group in
            for peer in cappedPeers.prefix(6) {
                group.addTask { [weak self] in
                    await self?.runPeerWireWorker(infoHashHex: infoHashHex, peer: peer)
                }
            }
            for await _ in group {
                if Date().timeIntervalSince(lastFastResumeSave) >= 15 {
                    lastFastResumeSave = Date()
                    saveFastResume(for: box)
                }
            }
        }

        if box.completedPieces.count >= meta.pieceHashes.count {
            box.state = .completed
            box.speedBytesPerSec = 0
        }
        saveFastResume(for: box)
        notifyActiveCount()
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
    private func runPeerWireWorker(infoHashHex: String, peer: PeerEndpoint) async {
        guard let box = sessions[infoHashHex], let meta = box.metadata,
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

        // Send Interested (length=1, id=2)
        _ = await sendAll(Data([0, 0, 0, 1, 2]), on: connection)

        var peerChoking = true
        let expectedGeneration = box.generation
        while !Task.isCancelled && box.generation == expectedGeneration {
            if !peerChoking {
                guard let pieceIndex = leaseNextPiece(in: box, totalPieces: meta.pieceHashes.count) else {
                    break
                }
                let pieceSize = pieceLength(for: pieceIndex, meta: meta)
                if let pieceBytes = await downloadPiece(index: pieceIndex, length: pieceSize, on: connection) {
                    let digest = Data(Insecure.SHA1.hash(data: pieceBytes))
                    if digest == meta.pieceHashes[pieceIndex], box.generation == expectedGeneration {
                        commitPiece(index: pieceIndex, data: pieceBytes, into: box, meta: meta)
                    } else {
                        box.inFlightPieces.removeValue(forKey: pieceIndex)
                    }
                } else {
                    box.inFlightPieces.removeValue(forKey: pieceIndex)
                    break
                }
                continue
            }

            guard let lenData = await receiveExact(4, on: connection) else { break }
            let msgLen = Int(lenData.withUnsafeBytes { $0.load(as: UInt32.self).bigEndian })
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
                let msgLen = Int(lenData.withUnsafeBytes { $0.load(as: UInt32.self).bigEndian })
                if msgLen == 0 { continue }
                guard msgLen <= 256 * 1024, let payload = await receiveExact(msgLen, on: connection) else { return nil }
                if payload[0] == 7, payload.count >= 9 {
                    let pIdx = Int(payload.subdata(in: 1..<5).withUnsafeBytes { $0.load(as: UInt32.self).bigEndian })
                    let pBegin = Int(payload.subdata(in: 5..<9).withUnsafeBytes { $0.load(as: UInt32.self).bigEndian })
                    if pIdx == index && pBegin == offset {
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
        let now = Date()
        box.inFlightPieces = box.inFlightPieces.filter { now.timeIntervalSince($0.value) < 20 }
        let candidate = box.priorityPieces.first(where: { !box.completedPieces.contains($0) && box.inFlightPieces[$0] == nil })
            ?? (0..<totalPieces).first(where: { !box.completedPieces.contains($0) && box.inFlightPieces[$0] == nil })
        if let candidate {
            box.inFlightPieces[candidate] = now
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

    private func commitPiece(index: Int, data: Data, into box: SessionBox, meta: TorrentMetadata) {
        defer { box.inFlightPieces.removeValue(forKey: index) }
        let byteOffset = UInt64(index) * UInt64(meta.pieceLength)
        do {
            let fh = try FileHandle(forWritingTo: box.storageFileURL)
            defer { try? fh.close() }
            try fh.seek(toOffset: byteOffset)
            try fh.write(contentsOf: data)
            try fh.synchronize()
            if box.completedPieces.insert(index).inserted {
                box.downloadedBytes += Int64(data.count)
                box.speedBytesPerSec = Int64(data.count)
            }
        } catch {
            box.lastError = "本地写入失败：\(error.localizedDescription)"
        }
    }

    private func saveFastResume(for box: SessionBox) {
        let resumeURL = box.downloadDir.appendingPathComponent("fastresume.json")
        let rec = FastResumeRecord(
            infoHashHex: box.infoHashHex,
            completedPieces: Array(box.completedPieces).sorted(),
            updatedAtMillis: Int64(Date().timeIntervalSince1970 * 1000)
        )
        if let data = try? JSONEncoder().encode(rec) {
            try? data.write(to: resumeURL, options: .atomic)
        }
    }

    private func loadFastResume(into box: SessionBox) {
        let resumeURL = box.downloadDir.appendingPathComponent("fastresume.json")
        guard let meta = box.metadata,
              let attrs = try? FileManager.default.attributesOfItem(atPath: box.storageFileURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.int64Value,
              fileSize >= meta.totalLength,
              let data = try? Data(contentsOf: resumeURL),
              let rec = try? JSONDecoder().decode(FastResumeRecord.self, from: data) else { return }
        let validPieces = rec.completedPieces.filter { $0 >= 0 && $0 < meta.pieceHashes.count }
        box.completedPieces = Set(validPieces)
        box.downloadedBytes = validPieces.reduce(0) { $0 + Int64(pieceLength(for: $1, meta: meta)) }
    }

    private func notifyActiveCount() {
        let activeCount = sessions.values.filter {
            $0.state == .downloading || $0.state == .connectingPeers || $0.state == .resolvingMetadata
        }.count
        if let handler = onActiveCountChanged {
            Task { @MainActor in handler(activeCount) }
        }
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
        await withCheckedContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { error in
                continuation.resume(returning: error == nil)
            })
        }
    }

    private func receiveExact(_ count: Int, on connection: NWConnection) async -> Data? {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                if error != nil || data == nil || data!.count < count {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(returning: data)
                }
            }
        }
    }
}

private extension Data {
    mutating func appendBigEndian(_ value: UInt32) {
        var be = value.bigEndian
        Swift.withUnsafeBytes(of: &be) { append(contentsOf: $0) }
    }
}
