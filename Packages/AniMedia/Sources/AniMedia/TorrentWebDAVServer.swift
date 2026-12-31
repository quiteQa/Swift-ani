#if os(iOS)
import Foundation
import Network
import Darwin

/// Read-only Wi-Fi sharing for explicitly published, verified torrent output.
public actor TorrentWebDAVServer {
    public struct Endpoint: Sendable {
        public let url: URL
        public let password: String
        public let username = "animeko"
    }

    private struct Item {
        let path: String
        let name: String
        let url: URL
    }

    private var listener: NWListener?
    private var startContinuation: CheckedContinuation<UInt16, Error>?
    private var files: [String: Item] = [:]
    private var connections: [UUID: NWConnection] = [:]
    private var authorization = Data()
    private let ioQueue = DispatchQueue(label: "org.animeko.webdav")

    public init() {}

    public func start(sharing shared: [TorrentSharedFile]) async throws -> Endpoint {
        guard listener == nil, let address = Self.wifiAddress(), !shared.isEmpty else {
            throw URLError(.resourceUnavailable)
        }
        let password = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        authorization = Data("animeko:\(password)".utf8)
        files = Dictionary(uniqueKeysWithValues: shared.prefix(10_000).enumerated().map { index, file in
            let name = file.url.lastPathComponent
            let path = "/\(index + 1)-\(name)"
            return (path, Item(path: path, name: name, url: file.url))
        })
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .wifi
        let opened = try NWListener(using: parameters, on: .any)
        listener = opened
        opened.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            Task { await self.accept(connection) }
        }
        opened.stateUpdateHandler = { [weak self] state in
            Task { await self?.listenerChanged(state, listener: opened) }
        }
        do {
            let port = try await withCheckedThrowingContinuation { continuation in
                startContinuation = continuation
                opened.start(queue: ioQueue)
            }
            guard listener === opened, let url = URL(string: "http://\(address):\(port)/") else { throw URLError(.cancelled) }
            return Endpoint(url: url, password: password)
        } catch {
            if listener === opened { stop() }
            throw error
        }
    }

    public func stop() {
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        let pending = startContinuation
        startContinuation = nil
        pending?.resume(throwing: URLError(.cancelled))
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
        files.removeAll()
        authorization.removeAll()
    }

    private func listenerChanged(_ state: NWListener.State, listener: NWListener) {
        guard self.listener === listener else { return }
        switch state {
        case .ready:
            let pending = startContinuation
            startContinuation = nil
            if let port = listener.port { pending?.resume(returning: port.rawValue) }
            else { pending?.resume(throwing: URLError(.cannotConnectToHost)) }
        case .failed(let error), .waiting(let error):
            let pending = startContinuation
            startContinuation = nil
            pending?.resume(throwing: error)
            stop()
        case .cancelled: stop()
        default: break
        }
    }

    private func accept(_ connection: NWConnection) async {
        guard listener != nil, connections.count < 12 else { connection.cancel(); return }
        let id = UUID()
        connections[id] = connection
        connection.start(queue: ioQueue)
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(10)) }
            catch { return }
            connection.cancel()
        }
        defer {
            timeout.cancel()
            connections.removeValue(forKey: id)
            connection.cancel()
        }
        guard let request = await readRequest(connection) else { return }
        timeout.cancel()
        let parts = request[0].split(separator: " ")
        guard parts.count == 3, let target = parts[1].split(separator: "?", maxSplits: 1).first,
              let path = target.removingPercentEncoding, path.hasPrefix("/") else {
            _ = await sendResponse(connection, status: "400 Bad Request")
            return
        }
        let headers = request.dropFirst()
        let supplied = header("Authorization", in: headers)
        guard let supplied, supplied.lowercased().hasPrefix("basic "),
              let credential = Data(base64Encoded: String(supplied.dropFirst(6))), isAuthorized(credential) else {
            _ = await sendResponse(connection, status: "401 Unauthorized",
                                   extra: ["WWW-Authenticate: Basic realm=\"Animeko WebDAV\""])
            return
        }
        let method = String(parts[0])
        let item = files[path]
        switch method {
        case "OPTIONS":
            _ = await sendResponse(connection, status: "200 OK", extra: ["DAV: 1", "Allow: OPTIONS, PROPFIND, GET, HEAD"])
        case "PROPFIND":
            guard path == "/" || item != nil else { _ = await sendResponse(connection, status: "404 Not Found"); return }
            let depth = header("Depth", in: headers)
            guard depth != "infinity" else { _ = await sendResponse(connection, status: "403 Forbidden"); return }
            let contents = (path == "/" && depth != "0") ? Array(files.values) : []
            let root = path == "/" ? Self.properties(path: "/", name: "Animeko", size: nil) : ""
            let members = ([item].compactMap { $0 } + contents).compactMap { file -> String? in
                guard let size = Self.fileSize(file.url) else { return nil }
                return Self.properties(path: file.path, name: file.name, size: size)
            }.joined()
            let xml = "<?xml version=\"1.0\" encoding=\"utf-8\"?><D:multistatus xmlns:D=\"DAV:\">\(root)\(members)</D:multistatus>"
            _ = await sendResponse(connection, status: "207 Multi-Status",
                                   extra: ["Content-Type: application/xml; charset=utf-8", "DAV: 1"], body: Data(xml.utf8))
        case "GET", "HEAD":
            guard let item else { _ = await sendResponse(connection, status: "404 Not Found"); return }
            await sendFile(item, range: header("Range", in: headers), head: method == "HEAD", to: connection)
        default:
            _ = await sendResponse(connection, status: "405 Method Not Allowed", extra: ["Allow: OPTIONS, PROPFIND, GET, HEAD"])
        }
    }

    private func readRequest(_ connection: NWConnection) async -> [String]? {
        let marker = Data("\r\n\r\n".utf8)
        let limit = 16_384
        var data = Data()
        while data.count < limit {
            let chunk: Data? = await withCheckedContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: limit - data.count) { bytes, _, _, error in
                    continuation.resume(returning: error == nil ? bytes : nil)
                }
            }
            guard let chunk, !chunk.isEmpty else { return nil }
            data.append(chunk)
            if let end = data.range(of: marker), let text = String(data: data[..<end.lowerBound], encoding: .utf8) {
                return text.components(separatedBy: "\r\n")
            }
        }
        return nil
    }

    private func header(_ name: String, in headers: ArraySlice<String>) -> String? {
        let prefix = name.lowercased() + ":"
        return headers.first { $0.lowercased().hasPrefix(prefix) }?.dropFirst(prefix.count)
            .trimmingCharacters(in: .whitespaces)
    }

    private func isAuthorized(_ candidate: Data) -> Bool {
        guard !authorization.isEmpty, candidate.count == authorization.count else { return false }
        return zip(candidate, authorization).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private func sendFile(_ item: Item, range: String?, head: Bool, to connection: NWConnection) async {
        guard let size = Self.fileSize(item.url), let handle = try? FileHandle(forReadingFrom: item.url) else {
            _ = await sendResponse(connection, status: "404 Not Found")
            return
        }
        defer { try? handle.close() }
        let selected: Range<Int64>
        if let range {
            guard let parsed = LocalTorrentHTTPServer.parseByteRange(header: "Range: " + range, totalLength: size) else {
                _ = await sendResponse(connection, status: "416 Range Not Satisfiable", extra: ["Content-Range: bytes */\(size)"])
                return
            }
            selected = parsed
        } else {
            selected = 0..<size
        }
        var headers = ["Content-Type: application/octet-stream", "Accept-Ranges: bytes"]
        if range != nil {
            headers.append("Content-Range: bytes \(selected.lowerBound)-\(selected.upperBound - 1)/\(size)")
        }
        guard await sendResponse(connection, status: range == nil ? "200 OK" : "206 Partial Content",
                                 extra: headers, length: Int64(selected.count)), !head else { return }
        do {
            try handle.seek(toOffset: UInt64(selected.lowerBound))
            var remaining = selected.count
            while remaining > 0 {
                let count = min(remaining, 256 * 1024)
                guard let data = try handle.read(upToCount: count), !data.isEmpty, await send(data, to: connection) else { break }
                remaining -= data.count
            }
        } catch { return }
    }

    private func sendResponse(_ connection: NWConnection, status: String, extra: [String] = [],
                              body: Data = Data(), length: Int64? = nil) async -> Bool {
        let lines = ["HTTP/1.1 " + status, "Connection: close", "Content-Length: \(length ?? Int64(body.count))"] + extra
        return await send(Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8) + body, to: connection)
    }

    private func send(_ data: Data, to connection: NWConnection) async -> Bool {
        await withCheckedContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { error in continuation.resume(returning: error == nil) })
        }
    }

    private static func fileSize(_ url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
        return values.fileSize.map(Int64.init)
    }

    private static func properties(path: String, name: String, size: Int64?) -> String {
        let display = name.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "?#&%"))
        let link = path.addingPercentEncoding(withAllowedCharacters: allowed) ?? "/"
        let attributes = size.map { "<D:resourcetype/><D:getcontentlength>\($0)</D:getcontentlength>" }
            ?? "<D:resourcetype><D:collection/></D:resourcetype>"
        return "<D:response><D:href>\(link)</D:href><D:propstat><D:prop><D:displayname>\(display)</D:displayname>\(attributes)</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>"
    }

    private static func wifiAddress() -> String? {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let interfaces else { return nil }
        defer { freeifaddrs(interfaces) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = interfaces
        while let current = pointer {
            defer { pointer = current.pointee.ifa_next }
            guard String(cString: current.pointee.ifa_name) == "en0", let address = current.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET) else { continue }
            let capacity = Int(NI_MAXHOST)
            var addressString = [CChar](repeating: 0, count: capacity)
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &addressString, socklen_t(capacity),
                           nil, 0, NI_NUMERICHOST) == 0 {
                return String(decoding: addressString.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            }
        }
        return nil
    }
}
#endif
