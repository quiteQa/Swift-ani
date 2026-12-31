#if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
import Foundation
import AniCore
import AniTorrentNative
import BackgroundTasks
import UserNotifications

private struct NativeTorrentError: LocalizedError {
    let errorDescription: String?

    init(_ message: String) { errorDescription = message }

    static func bridge() -> Self {
        let message = String(cString: at_error())
        return Self(message.isEmpty ? "BitTorrent operation failed." : message)
    }
}

private final class NativeTorrentSource {
    let pointer: OpaquePointer
    let v1: String
    let v2: String
    let name: String
    var key: String { v1.isEmpty ? v2 : v1 }

    init(magnet: String?, metainfo: Data?) throws {
        let parsed: OpaquePointer?
        if let magnet {
            parsed = magnet.withCString { at_source_create($0, nil, 0) }
        } else {
            parsed = metainfo?.withUnsafeBytes { at_source_create(nil, $0.baseAddress, $0.count) }
        }
        guard let parsed else { throw NativeTorrentError.bridge() }
        pointer = parsed
        v1 = String(cString: at_source_hash(parsed, 0))
        v2 = String(cString: at_source_hash(parsed, 1))
        name = String(cString: at_source_name(parsed))
    }

    deinit { at_source_destroy(pointer) }
}

private final class NativeTorrentTask {
    let pointer: OpaquePointer

    init(_ pointer: OpaquePointer) { self.pointer = pointer }

    deinit { at_task_destroy(pointer) }
}

private final class NativeTorrentSession {
    let pointer: OpaquePointer

    init() throws {
        guard let pointer = at_session_create() else { throw NativeTorrentError.bridge() }
        self.pointer = pointer
    }

    deinit { at_session_destroy(pointer) }
}

private final class TorrentNetworkCollector {
    var trackers: [TorrentTracker] = []
    var peers: [TorrentPeer] = []
}

private final class TorrentBackgroundLease: @unchecked Sendable {
    private let rawTask: BGTask

    @available(iOS 26.0, *)
    init(_ task: BGContinuedProcessingTask) { self.rawTask = task }

    @available(iOS 26.0, *)
    var task: BGContinuedProcessingTask {
        guard let task = rawTask as? BGContinuedProcessingTask else { preconditionFailure("Invalid background task") }
        return task
    }
}

actor LibtorrentDownloadQueue {
    private enum Mode: String, Codable {
        case selecting, running, paused
    }

    private struct Record: Codable {
        let hash: String
        let v1: String
        let v2: String
        let name: String
        let magnet: String?
        let maxConnections: Int
        var mode: Mode = .selecting
        var priorities: [Int: TorrentFilePriority]?
        var seedAfterDownload = false
        var notifyOnCompletion: Bool?
        var completionNotified: Bool?
        var automaticallySelectFiles: Bool?
        var trackers: [String]?
        var sequentialDownload: Bool?
    }

    private final class Entry {
        var record: Record
        let directory: URL
        var payload: URL { directory.appendingPathComponent("files", isDirectory: true) }
        var handle: NativeTorrentTask?
        var status = ATStatus()
        var layout: [TorrentDownloadFile]?
        var slots = 0
        var applied = false
        var pendingPriorities: [UInt8]?
        var nativeMode: Int32?
        var lastError: String?
        var lastCheckpoint = Date.distantPast

        init(record: Record, directory: URL) {
            self.record = record
            self.directory = directory
        }
    }

    private let httpClient: AniHTTPClient
    private let directory: URL
    private let legacy: PureSwiftTorrentEngine
    private let httpServer = LocalTorrentHTTPServer()
    private var session: NativeTorrentSession?
    private var entries: [String: Entry] = [:]
    private var peerFilter: [ATBlockedRange] = []
    private var foreground = true
    private var didRestore = false
    private var ticker: Task<Void, Never>?
    private var pendingBackgroundJobs: [String: String] = [:]
    private var backgroundJobs: [String: TorrentBackgroundLease] = [:]
    private let log: AniLogger

    init(httpClient: AniHTTPClient, directory: URL, legacy: PureSwiftTorrentEngine, logWriter: DailyRollingFileLogWriter?) {
        self.httpClient = httpClient
        self.directory = directory
        self.legacy = legacy
        self.log = AniLogger(category: "Libtorrent", fileWriter: logWriter)
    }

    func setForeground(_ foreground: Bool) {
        self.foreground = foreground
        syncSessionPower()
        if foreground {
            restoreIfNeeded()
        } else {
            for entry in entries.values {
                refresh(entry)
                checkpoint(entry)
            }
        }
        tick()
        startTicker()
    }

    private func syncSessionPower() {
        guard let session else { return }
        if at_session_foreground(session.pointer, foreground || !backgroundJobs.isEmpty ? 1 : 0) == 0 {
            log.warning(NativeTorrentError.bridge().localizedDescription)
        }
    }

    @available(iOS 26.0, *)
    func requestBackgroundDownload(_ id: String) throws {
        let entry = try find(id)
        guard foreground, entry.record.mode == .running, entry.record.priorities != nil, !isComplete(entry) else {
            throw URLError(.resourceUnavailable)
        }
        guard pendingBackgroundJobs[id] == nil else { return }
        let prefix = Bundle.main.bundleIdentifier ?? "org.animeko.animeko"
        let identifier = "\(prefix).torrent.\(UUID().uuidString)"
        let scheduler = BGTaskScheduler.shared
        guard scheduler.register(forTaskWithIdentifier: identifier, using: nil, launchHandler: { [weak self] task in
            guard let processing = task as? BGContinuedProcessingTask, let self else {
                task.setTaskCompleted(success: false)
                return
            }
            let lease = TorrentBackgroundLease(processing)
            Task { await self.acceptBackgroundJob(lease, for: id, identifier: identifier) }
        }) else {
            throw URLError(.resourceUnavailable)
        }
        let request = BGContinuedProcessingTaskRequest(
            identifier: identifier, title: entry.record.name,
            subtitle: AniL10n.string(forKey: "bt_background_subtitle", fallback: "BitTorrent download")
        )
        request.strategy = .queue
        pendingBackgroundJobs[id] = identifier
        do {
            try scheduler.submit(request)
        } catch {
            pendingBackgroundJobs.removeValue(forKey: id)
            throw error
        }
    }

    @available(iOS 26.0, *)
    private func acceptBackgroundJob(_ lease: TorrentBackgroundLease, for id: String, identifier: String) {
        guard pendingBackgroundJobs[id] == identifier, let entry = entries[id],
              entry.record.mode == .running, entry.lastError == nil else {
            lease.task.setTaskCompleted(success: false)
            return
        }
        lease.task.progress.totalUnitCount = 1000
        lease.task.expirationHandler = { [weak self] in
            Task { await self?.finishBackgroundJob(id, identifier: identifier, success: false) }
        }
        backgroundJobs[id] = lease
        syncSessionPower()
        tick()
        startTicker()
    }

    private func finishBackgroundJob(_ id: String, identifier: String? = nil, success: Bool) {
        if let identifier, pendingBackgroundJobs[id] != identifier { return }
        guard let request = pendingBackgroundJobs.removeValue(forKey: id) else { return }
        let lease = backgroundJobs.removeValue(forKey: id)
        if #available(iOS 26.0, *), let lease {
            if success { lease.task.progress.completedUnitCount = 1000 }
            if let entry = entries[id] {
                refresh(entry)
                checkpoint(entry)
            }
            lease.task.setTaskCompleted(success: success)
        } else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: request)
        }
        syncSessionPower()
    }

    func updateBlockedIPRanges(_ ranges: [IPSequenceRange]) {
        peerFilter = ranges.map { range in
            switch range {
            case .ipv4(let value):
                return ATBlockedRange(first_high: 0, first_low: UInt64(value.lowerBound),
                                      last_high: 0, last_low: UInt64(value.upperBound), ipv6: 0)
            case .ipv6(let value):
                return ATBlockedRange(first_high: value.lowerBound.high, first_low: value.lowerBound.low,
                                      last_high: value.upperBound.high, last_low: value.upperBound.low, ipv6: 1)
            }
        }
        if let session, !applyFilter(session) {
            log.warning(NativeTorrentError.bridge().localizedDescription)
        }
    }

    func add(from url: URL, maxConnections: Int, automaticallySelectFiles: Bool) async throws -> TorrentSessionSnapshot {
        let magnet: String?
        let metainfo: Data?
        switch url.scheme?.lowercased() {
        case "magnet":
            guard url.absoluteString.utf8.count <= 65_536 else { throw URLError(.badURL) }
            magnet = url.absoluteString
            metainfo = nil
        case "file" where url.pathExtension.lowercased() == "torrent":
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            metainfo = try file.read(upToCount: TorrentMetadata.maxTorrentFileBytes + 1) ?? Data()
            magnet = nil
        case "http", "https":
            guard let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else {
                throw URLError(.badURL)
            }
            metainfo = try await httpClient.fetchDocument(from: url, maximumBytes: TorrentMetadata.maxTorrentFileBytes)
            magnet = nil
        default:
            throw URLError(.unsupportedURL)
        }

        let source = try NativeTorrentSource(magnet: magnet, metainfo: metainfo)
        if !source.v1.isEmpty, let existing = await legacy.savedSession(infoHashHex: source.v1) {
            return existing
        }
        try Task.checkCancellation()
        guard foreground else { throw URLError(.cancelled) }
        restoreIfNeeded()
        if let existing = entries.values.first(where: {
            (!source.v1.isEmpty && $0.record.v1 == source.v1) || (!source.v2.isEmpty && $0.record.v2 == source.v2)
        }) { return snapshot(existing) }

        let nativeSession = try openSession()
        let entry = Entry(
            record: Record(hash: source.key, v1: source.v1, v2: source.v2,
                           name: source.name.isEmpty ? source.key : source.name,
                           magnet: magnet, maxConnections: maxConnections, automaticallySelectFiles: automaticallySelectFiles),
            directory: directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        )
        do {
            try FileManager.default.createDirectory(at: entry.payload, withIntermediateDirectories: true)
            var payload = entry.payload
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try payload.setResourceValues(values)
            if let metainfo {
                try metainfo.write(to: entry.directory.appendingPathComponent("source.torrent"), options: .atomic)
            }
            try attach(entry, source: source, session: nativeSession)
            try persist(entry.record, in: entry)
        } catch {
            if let handle = entry.handle { _ = at_task_remove(nativeSession.pointer, handle.pointer) }
            try? FileManager.default.removeItem(at: entry.directory)
            throw error
        }
        entries[entry.record.hash] = entry
        refresh(entry)
        startTicker()
        return snapshot(entry)
    }

    func listSessions() -> [TorrentSessionSnapshot] {
        restoreIfNeeded()
        startTicker()
        return entries.values.map(snapshot)
    }

    func pause(_ id: String) throws {
        let entry = try find(id)
        var updated = entry.record
        updated.mode = .paused
        try persist(updated, in: entry)
        finishBackgroundJob(id, success: false)
        refresh(entry)
        checkpoint(entry)
    }

    func resume(_ id: String) throws {
        guard foreground else { throw URLError(.cancelled) }
        let entry = try find(id)
        if entry.handle == nil { try reattach(entry) }
        var updated = entry.record
        updated.mode = updated.priorities == nil ? .selecting : .running
        try persist(updated, in: entry)
        entry.lastError = nil
        // Resume clears libtorrent's disk error before applying transfer policy again.
        if let handle = entry.handle, at_task_run(handle.pointer, 1) == 0 { throw NativeTorrentError.bridge() }
        entry.nativeMode = 1
        entry.pendingPriorities = nil
        entry.applied = false
        refresh(entry)
        startTicker()
    }

    func remove(_ id: String) throws {
        let entry = try find(id)
        let removedDirectory = directory.appendingPathComponent(".removed-\(entry.directory.lastPathComponent)")
        let manifest = entry.directory.appendingPathComponent("task.json")
        let removedManifest = entry.directory.appendingPathComponent(".removed-task.json")
        try FileManager.default.moveItem(at: manifest, to: removedManifest)
        if let session, let handle = entry.handle, at_task_remove(session.pointer, handle.pointer) == 0 {
            let error = NativeTorrentError.bridge()
            try FileManager.default.moveItem(at: removedManifest, to: manifest)
            throw error
        }
        entries.removeValue(forKey: id)
        finishBackgroundJob(id, success: false)
        try FileManager.default.moveItem(at: entry.directory, to: removedDirectory)
        try FileManager.default.removeItem(at: removedDirectory)
    }

    func files(_ id: String) throws -> [TorrentDownloadFile] {
        let entry = try find(id)
        guard let handle = entry.handle, entry.layout != nil else {
            throw NativeTorrentError(AniL10n.string(forKey: "bt_native_metadata_wait", fallback: "Waiting for torrent metadata."))
        }
        let (files, _) = try readFiles(handle, includeProgress: true)
        return files.map { file in
            TorrentDownloadFile(id: file.id, path: file.path, size: file.size, verifiedBytes: file.verifiedBytes,
                                priority: entry.record.priorities.map { $0[file.id] ?? .skip } ?? .normal)
        }
    }

    func setFiles(_ priorities: [Int: TorrentFilePriority], id: String, seedAfterDownload: Bool) throws {
        let entry = try find(id)
        guard let layout = entry.layout else { throw URLError(.resourceUnavailable) }
        guard entry.status.seed == 0 || entry.record.priorities == nil else {
            throw NativeTorrentError(AniL10n.string(forKey: "bt_native_all_verified", fallback: "All torrent files are already verified."))
        }
        let selected = priorities.filter { $0.value != .skip }
        let indices = Set(layout.map(\.id))
        guard layout.contains(where: { selected[$0.id] != nil && $0.size > 0 }),
              Set(selected.keys).isSubset(of: indices) else {
            throw NativeTorrentError(AniL10n.string(forKey: "bt_native_select_required", fallback: "Select at least one non-empty file."))
        }
        var updated = entry.record
        let wasSelecting = updated.priorities == nil
        updated.priorities = selected
        updated.seedAfterDownload = seedAfterDownload
        if wasSelecting { updated.mode = .running }
        try persist(updated, in: entry)
        entry.applied = false
        entry.pendingPriorities = nil
        refresh(entry)
        checkpoint(entry)
        startTicker()
    }

    func setSeeding(_ enabled: Bool, id: String) throws {
        let entry = try find(id)
        var updated = entry.record
        updated.seedAfterDownload = enabled
        if enabled, updated.priorities != nil, entry.status.finished != 0 {
            updated.mode = .running
        }
        try persist(updated, in: entry)
        refresh(entry)
        checkpoint(entry)
        startTicker()
    }

    func setCompletionNotification(_ enabled: Bool, id: String) throws {
        let entry = try find(id)
        var updated = entry.record
        updated.notifyOnCompletion = enabled
        try persist(updated, in: entry)
    }

    func downloadedFiles(_ id: String) -> [TorrentSharedFile] {
        guard let files = try? files(id), let entry = entries[id] else { return [] }
        return files.compactMap { file in
            guard let url = verifiedURL(file, in: entry) else { return nil }
            return TorrentSharedFile(id: file.id, path: file.path, url: url)
        }
    }

    func networkDetails(_ id: String) throws -> TorrentNetworkDetails {
        guard let handle = try find(id).handle else { throw URLError(.resourceUnavailable) }
        let output = TorrentNetworkCollector()
        let result = at_task_network(handle.pointer, Unmanaged.passUnretained(output).toOpaque(), { context, url, tier, verified in
            guard let context, let url else { return }
            let output = Unmanaged<TorrentNetworkCollector>.fromOpaque(context).takeUnretainedValue()
            output.trackers.append(TorrentTracker(url: String(cString: url), tier: Int(tier), responded: verified != 0))
        }, { context, address, port, client, progress, download, upload in
            guard let context, let address, let client else { return }
            let output = Unmanaged<TorrentNetworkCollector>.fromOpaque(context).takeUnretainedValue()
            output.peers.append(TorrentPeer(
                address: String(cString: address), port: port, client: String(cString: client),
                progress: Double(progress) / 1_000_000, downloadRate: Int64(download), uploadRate: Int64(upload)
            ))
        })
        guard result != 0 else { throw NativeTorrentError.bridge() }
        return TorrentNetworkDetails(trackers: output.trackers, peers: output.peers)
    }

    func setTrackers(_ urls: [String], id: String) throws {
        let entry = try find(id)
        guard let handle = entry.handle else { throw URLError(.resourceUnavailable) }
        guard urls.count <= 128, urls.allSatisfy({ value in
            guard let url = URL(string: value), let scheme = url.scheme?.lowercased() else { return false }
            return ["http", "https", "udp"].contains(scheme) && url.host != nil && url.user == nil
                && url.password == nil && value.utf8.count <= 4096 && !value.contains(where: \.isWhitespace)
        }) else { throw URLError(.badURL) }
        var seen: Set<String> = []
        let unique = urls.filter { seen.insert($0).inserted }
        var updated = entry.record
        updated.trackers = unique
        try persist(updated, in: entry)
        try applyTrackers(unique, to: handle)
        checkpoint(entry)
    }

    func reannounce(_ id: String) throws {
        guard let handle = try find(id).handle else { throw URLError(.resourceUnavailable) }
        guard at_task_reannounce(handle.pointer) != 0 else { throw NativeTorrentError.bridge() }
    }

    func setSequential(_ enabled: Bool, id: String) throws {
        let entry = try find(id)
        guard let handle = entry.handle else { throw URLError(.resourceUnavailable) }
        var updated = entry.record
        updated.sequentialDownload = enabled
        try persist(updated, in: entry)
        guard at_task_sequential(handle.pointer, enabled ? 1 : 0) != 0 else { throw NativeTorrentError.bridge() }
        checkpoint(entry)
    }

    private func applyTrackers(_ urls: [String], to handle: NativeTorrentTask) throws {
        let allocated = urls.map { strdup($0) }
        defer { for pointer in allocated { free(pointer) } }
        guard allocated.allSatisfy({ $0 != nil }) else { throw URLError(.resourceUnavailable) }
        let pointers = allocated.map { $0.map { UnsafePointer($0) } }
        guard pointers.withUnsafeBufferPointer({ at_task_trackers(handle.pointer, $0.baseAddress, $0.count) }) != 0 else {
            throw NativeTorrentError.bridge()
        }
    }

    func playableFiles(_ id: String) -> [TorrentVideoFile] {
        guard let entry = entries[id] else { return [] }
        return videoFiles(entry).map { TorrentVideoFile(id: $0.id, name: $0.path) }
    }

    func playbackURL(_ id: String, index: Int?) async throws -> URL? {
        guard let entry = entries[id] else { return nil }
        let candidates = videoFiles(entry)
        let file = index.flatMap { index in candidates.first { $0.id == index } }
            ?? (index == nil && candidates.count == 1 ? candidates.first : nil)
        guard let file else { return nil }
        if let verified = try? files(id).first(where: { $0.id == file.id }), let url = verifiedURL(verified, in: entry) {
            return url
        }
        guard entry.record.mode == .running, entry.applied, entry.lastError == nil else { return nil }
        await httpServer.configure(
            fileInfoProvider: { [weak self] id, index in await self?.streamInfo(id: id, index: index) },
            rangeDataProvider: { [weak self] id, index, range in
                guard let self else { throw URLError(.cancelled) }
                return try await self.readStream(id: id, index: index, range: range)
            }
        )
        let ext = URL(fileURLWithPath: file.path).pathExtension.lowercased()
        return try await httpServer.streamURL(forInfoHashHex: id, fileIndex: file.id, fileExtension: ext)
    }

    private func videoFiles(_ entry: Entry) -> [TorrentDownloadFile] {
        (entry.layout ?? []).filter {
            entry.record.priorities?[$0.id] != nil && $0.size > 0
                && TorrentFileDescriptor(path: $0.path, offset: 0, length: $0.size).isVideoFile
        }
    }

    private func streamInfo(id: String, index: Int) -> (totalLength: Int64, contentType: String)? {
        guard let entry = entries[id], let file = videoFiles(entry).first(where: { $0.id == index }) else { return nil }
        let ext = URL(fileURLWithPath: file.path).pathExtension.lowercased()
        let mime = ["mp4": "video/mp4", "m4v": "video/mp4", "mov": "video/quicktime",
                    "webm": "video/webm", "mkv": "video/x-matroska"][ext] ?? "application/octet-stream"
        return (file.size, mime)
    }

    private func readStream(id: String, index: Int, range: Range<Int64>) async throws -> Data {
        guard let entry = entries[id], let file = videoFiles(entry).first(where: { $0.id == index }),
              range.lowerBound >= 0, range.upperBound <= file.size, !range.isEmpty,
              let url = payloadURL(file, in: entry), let task = entry.handle else { throw URLError(.fileDoesNotExist) }
        let deadline = Date().addingTimeInterval(25)
        var prioritize: Int32 = 1
        while Date() < deadline {
            try Task.checkCancellation()
            guard entries[id] === entry, entry.record.priorities?[index] != nil, entry.lastError == nil else {
                throw URLError(.cancelled)
            }
            let result = at_task_file_range(task.pointer, Int32(index), range.lowerBound, Int64(range.count), prioritize)
            if result < 0 { throw NativeTorrentError.bridge() }
            if result == 1, let input = try? FileHandle(forReadingFrom: url) {
                defer { try? input.close() }
                try input.seek(toOffset: UInt64(range.lowerBound))
                if let data = try input.read(upToCount: range.count), data.count == range.count { return data }
            }
            guard entry.record.mode == .running else { throw URLError(.resourceUnavailable) }
            prioritize = 0
            try await Task.sleep(for: .milliseconds(250))
        }
        throw URLError(.timedOut)
    }

    private func verifiedURL(_ file: TorrentDownloadFile, in entry: Entry) -> URL? {
        guard file.size > 0, file.verifiedBytes == file.size, file.priority != .skip,
              let url = payloadURL(file, in: entry),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, values.fileSize.map(Int64.init) == file.size else { return nil }
        return url
    }

    private func payloadURL(_ file: TorrentDownloadFile, in entry: Entry) -> URL? {
        let url = entry.payload.appendingPathComponent(file.path).resolvingSymlinksInPath().standardizedFileURL
        let root = entry.payload.resolvingSymlinksInPath().standardizedFileURL.path
        return url.path.hasPrefix(root + "/") ? url : nil
    }

    private func openSession() throws -> NativeTorrentSession {
        if let session { return session }
        let opened = try NativeTorrentSession()
        guard applyFilter(opened), at_session_foreground(opened.pointer, foreground ? 1 : 0) != 0 else {
            throw NativeTorrentError.bridge()
        }
        session = opened
        return opened
    }

    private func applyFilter(_ session: NativeTorrentSession) -> Bool {
        peerFilter.withUnsafeBufferPointer { at_session_filter(session.pointer, $0.baseAddress, $0.count) != 0 }
    }

    private func restoreIfNeeded() {
        guard foreground, !didRestore else { return }
        didRestore = true
        let fileManager = FileManager.default
        let directories = (try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
        )) ?? []
        for dir in directories {
            guard UUID(uuidString: dir.lastPathComponent) != nil,
                  let data = try? Data(contentsOf: dir.appendingPathComponent("task.json")),
                  let record = try? JSONDecoder().decode(Record.self, from: data),
                  entries[record.hash] == nil else { continue }
            let entry = Entry(record: record, directory: dir)
            entries[record.hash] = entry
            do { try reattach(entry) }
            catch { entry.lastError = error.localizedDescription }
        }
    }

    private func reattach(_ entry: Entry) throws {
        let magnet = entry.record.magnet
        let metainfo = magnet == nil ? try Data(contentsOf: entry.directory.appendingPathComponent("source.torrent")) : nil
        let source = try NativeTorrentSource(magnet: magnet, metainfo: metainfo)
        guard source.key == entry.record.hash else { throw URLError(.cannotDecodeContentData) }
        try attach(entry, source: source, session: openSession())
    }

    private func attach(_ entry: Entry, source: NativeTorrentSource, session: NativeTorrentSession) throws {
        let saved = try? Data(contentsOf: entry.directory.appendingPathComponent("resume.dat"))
        let connections = Int32(clamping: entry.record.maxConnections)
        let task: OpaquePointer? = entry.payload.path.withCString { path in
            if let saved, let restored = saved.withUnsafeBytes({
                at_task_add(session.pointer, source.pointer, path, connections, $0.baseAddress, $0.count)
            }) { return restored }
            return at_task_add(session.pointer, source.pointer, path, connections, nil, 0)
        }
        guard let task else { throw NativeTorrentError.bridge() }
        let opened = NativeTorrentTask(task)
        do {
            if let trackers = entry.record.trackers { try applyTrackers(trackers, to: opened) }
            if let sequential = entry.record.sequentialDownload, at_task_sequential(task, sequential ? 1 : 0) == 0 {
                throw NativeTorrentError.bridge()
            }
        } catch {
            _ = at_task_remove(session.pointer, task)
            throw error
        }
        entry.handle = opened
        entry.nativeMode = 0
    }

    private func persist(_ updated: Record, in entry: Entry) throws {
        try JSONEncoder().encode(updated).write(to: entry.directory.appendingPathComponent("task.json"), options: .atomic)
        entry.record = updated
    }

    private func find(_ id: String) throws -> Entry {
        restoreIfNeeded()
        guard let entry = entries[id] else { throw URLError(.fileDoesNotExist) }
        return entry
    }

    private func readFiles(_ task: NativeTorrentTask, includeProgress: Bool) throws -> ([TorrentDownloadFile], Int) {
        guard let files = at_task_files(task.pointer, includeProgress ? 1 : 0) else { throw NativeTorrentError.bridge() }
        defer { at_files_destroy(files) }
        let descriptors = (0..<at_files_count(files)).map { index in
            let file = at_files_get(files, index)
            return TorrentDownloadFile(id: Int(file.index), path: String(cString: file.path),
                                       size: file.size, verifiedBytes: file.verified, priority: .normal)
        }
        return (descriptors, at_files_slot_count(files))
    }

    private func startTicker() {
        guard ticker == nil, foreground || !backgroundJobs.isEmpty, !entries.isEmpty else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
                guard let self else { return }
                if await !self.tick() { return }
            }
        }
    }

    @discardableResult
    private func tick() -> Bool {
        guard (foreground || !backgroundJobs.isEmpty), !entries.isEmpty else {
            ticker = nil
            return false
        }
        for entry in entries.values {
            refresh(entry)
            let id = entry.record.hash
            if pendingBackgroundJobs[id] != nil {
                if isComplete(entry) || entry.lastError != nil {
                    finishBackgroundJob(id, success: isComplete(entry))
                } else if #available(iOS 26.0, *), let lease = backgroundJobs[id] {
                    lease.task.progress.completedUnitCount = Int64(snapshot(entry).progress * 1000)
                }
            }
        }
        return true
    }

    private func refresh(_ entry: Entry) {
        guard let task = entry.handle else { return }
        guard foreground || backgroundJobs[entry.record.hash] != nil else {
            if entry.nativeMode != 0, at_task_run(task.pointer, 0) != 0 { entry.nativeMode = 0 }
            return
        }
        let wasFinished = isComplete(entry)
        do {
            guard at_task_status(task.pointer, &entry.status) != 0 else { throw NativeTorrentError.bridge() }
            if entry.layout == nil, entry.status.metadata != 0 {
                (entry.layout, entry.slots) = try readFiles(task, includeProgress: false)
                checkpoint(entry)
            }
            if entry.record.automaticallySelectFiles == true, entry.record.mode == .selecting,
               entry.record.priorities == nil, let files = entry.layout {
                var updated = entry.record
                updated.mode = .running
                updated.priorities = Dictionary(uniqueKeysWithValues: files.map { ($0.id, TorrentFilePriority.normal) })
                try persist(updated, in: entry)
            }

            if entry.layout != nil, let priorities = entry.record.priorities,
               !entry.applied, entry.status.checking == 0 {
                try applyPriorities(priorities, to: entry, task: task)
                if entry.applied, at_task_status(task.pointer, &entry.status) == 0 {
                    throw NativeTorrentError.bridge()
                }
            }
            let mode = transferMode(entry)
            if entry.nativeMode != mode {
                guard at_task_run(task.pointer, mode) != 0 else { throw NativeTorrentError.bridge() }
                entry.nativeMode = mode
            }
            if (!wasFinished && isComplete(entry))
                || (mode != 0 && Date().timeIntervalSince(entry.lastCheckpoint) >= 10) {
                checkpoint(entry)
            }
            if !wasFinished, isComplete(entry) {
                notifyCompletion(entry)
            }
        } catch {
            if entry.lastError != error.localizedDescription {
                log.warning("Torrent \(entry.record.hash): \(error.localizedDescription)")
            }
            entry.lastError = error.localizedDescription
            if entry.nativeMode != 0 {
                _ = at_task_run(task.pointer, 0)
                entry.nativeMode = 0
            }
        }
    }

    private func notifyCompletion(_ entry: Entry) {
        guard entry.record.notifyOnCompletion == true, entry.record.completionNotified != true,
              entry.record.priorities?.isEmpty == false else { return }
        var updated = entry.record
        updated.completionNotified = true
        do {
            try persist(updated, in: entry)
        } catch {
            log.warning("Could not record torrent completion: \(error.localizedDescription)")
            return
        }
        let id = "torrent-complete-\(updated.hash)"
        let name = updated.name
        Task {
            let content = UNMutableNotificationContent()
            content.title = AniL10n.string(forKey: "bt_completion_notification", fallback: "Download complete")
            content.body = name
            content.sound = .default
            do {
                try await UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: id, content: content, trigger: nil)
                )
            } catch {
                log.warning("Could not post torrent completion: \(error.localizedDescription)")
            }
        }
    }

    private func applyPriorities(_ selected: [Int: TorrentFilePriority], to entry: Entry, task: NativeTorrentTask) throws {
        if let pending = entry.pendingPriorities {
            let result = pending.withUnsafeBufferPointer {
                at_task_priorities_ready(task.pointer, $0.baseAddress, $0.count)
            }
            guard result >= 0 else { throw NativeTorrentError.bridge() }
            if result == 1 {
                entry.applied = true
                entry.pendingPriorities = nil
            }
            return
        }
        var priorities = Array(repeating: TorrentFilePriority.skip.rawValue, count: entry.slots)
        for (index, priority) in selected where priorities.indices.contains(index) { priorities[index] = priority.rawValue }
        let result = priorities.withUnsafeBufferPointer { at_task_prioritize(task.pointer, $0.baseAddress, $0.count) }
        guard result != 0 else { throw NativeTorrentError.bridge() }
        entry.pendingPriorities = priorities
    }

    private func transferMode(_ entry: Entry) -> Int32 {
        guard entry.record.mode != .paused else { return 0 }
        if entry.status.metadata == 0 { return 1 }
        guard entry.record.mode == .running else { return 0 }
        if !entry.applied { return 1 }
        if isComplete(entry) && !entry.record.seedAfterDownload { return 0 }
        return 2
    }

    private func isComplete(_ entry: Entry) -> Bool {
        entry.applied && entry.status.finished != 0 && entry.status.wanted > 0
            && entry.status.verified >= entry.status.wanted
    }

    private func checkpoint(_ entry: Entry) {
        guard let handle = entry.handle else { return }
        entry.lastCheckpoint = Date()
        guard let bytes = at_task_checkpoint(handle.pointer) else {
            log.warning("Could not checkpoint torrent \(entry.record.hash): \(NativeTorrentError.bridge().localizedDescription)")
            return
        }
        defer { at_bytes_destroy(bytes) }
        guard let data = at_bytes_data(bytes), at_bytes_size(bytes) > 0 else { return }
        do {
            try Data(bytes: data, count: at_bytes_size(bytes))
                .write(to: entry.directory.appendingPathComponent("resume.dat"), options: .atomic)
        } catch {
            log.warning("Could not write resume data for torrent \(entry.record.hash): \(error.localizedDescription)")
        }
    }

    private func snapshot(_ entry: Entry) -> TorrentSessionSnapshot {
        let status = entry.status
        let hasSelection = entry.record.priorities != nil
        let complete = isComplete(entry)
        let wantedFiles = entry.layout?.filter { entry.record.priorities?[$0.id] != nil } ?? []
        let videos = wantedFiles.filter { TorrentFileDescriptor(path: $0.path, offset: 0, length: $0.size).isVideoFile }
        let primary = videos.count == 1 ? videos.first : nil
        let state: TorrentSessionState
        if entry.lastError != nil { state = .failed }
        else if entry.record.mode == .paused && (!complete || entry.record.seedAfterDownload) { state = .paused }
        else if status.metadata == 0 { state = .resolvingMetadata }
        else if !hasSelection { state = .selectingFiles }
        else if status.checking != 0 || !entry.applied { state = .checkingFiles }
        else if complete {
            state = entry.record.seedAfterDownload && foreground && entry.nativeMode == 2 ? .seeding : .completed
        } else { state = status.peers > 0 ? .downloading : .connectingPeers }

        var result = TorrentSessionSnapshot(
            infoHashHex: entry.record.hash, name: entry.record.name, primaryFileName: primary?.path ?? entry.record.name,
            isNativeAVPlayerPlayable: primary.map {
                TorrentFileDescriptor(path: $0.path, offset: 0, length: $0.size).isNativeAVPlayerPlayable
            } ?? false,
            totalBytes: hasSelection ? (entry.applied ? status.wanted : wantedFiles.reduce(0) { $0 + $1.size }) : 0,
            downloadedBytes: entry.applied ? status.verified : 0,
            downloadSpeedBytesPerSec: state == .downloading ? Int64(status.download_rate) : 0,
            connectedPeers: state.isActive && foreground ? Int(status.peers) : 0,
            discoveredPeers: Int(status.known_peers), totalPieces: Int(status.pieces), completedPieces: Int(status.verified_pieces),
            state: state, streamURLString: nil, lastError: entry.lastError
        )
        result.nativeTransfer = NativeTorrentTransfer(
            canEditFiles: entry.layout != nil && (!hasSelection || status.seed == 0),
            canPlayFiles: !videos.isEmpty && (complete || entry.applied && state.isActive) && status.checking == 0,
            hasSelection: hasSelection, seedAfterDownload: entry.record.seedAfterDownload, uploadedBytes: status.uploaded,
            uploadBytesPerSecond: state.isActive && foreground ? Int64(status.upload_rate) : 0,
            notifyOnCompletion: entry.record.notifyOnCompletion,
            backgroundRequested: pendingBackgroundJobs[entry.record.hash] != nil,
            sequentialDownload: entry.record.sequentialDownload
        )
        return result
    }
}
#endif
