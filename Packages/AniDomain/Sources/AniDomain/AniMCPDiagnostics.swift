import AniAPI
import AniCore
import AniMedia
import AniPlayer
import Foundation

extension AniMCPServer {
    private struct DiagnosticError: LocalizedError {
        let message: String
        var errorDescription: String? { message }

        init(_ message: String) { self.message = message }
    }

    func executeDiagnosticTool(name: String, arguments: [String: Any]) async throws -> [String: Any]? {
        switch name {
        case "get_source_health": return await sourceHealth()
        case "start_source_diagnostics": return try await startDiagnostics(arguments)
        case "get_source_diagnostics": return try diagnosticsPage(arguments, cancel: false)
        case "cancel_source_diagnostics": return try diagnosticsPage(arguments, cancel: true)
        case "search_subjects": return try await searchSubjects(arguments)
        case "get_subject_episodes": return try await getSubjectEpisodes(arguments)
        case "get_trends": return try await getTrends(arguments)
        case "validate_selector_config": return try validateSelector(arguments)
        case "selector_run_step": return try await runSelectorStep(arguments)
        case "selector_resolve_episode": return try await resolveSelectorEpisode(arguments)
        case "get_selector_engine_docs": return ["ok": true, "markdown": Self.selectorGuide]
        case "test_subject_episode_source": return try await testEpisodeSource(arguments)
        case "test_resource_page_url": return try await testResourcePage(arguments)
        case "probe_video":
            let url = try httpURL(arguments["videoUrl"], field: "videoUrl")
            let headers = arguments["headers"] as? [String: String] ?? [:]
            return try await inspectVideo(ExtractedWebVideo(streamURL: url, headers: headers), args: arguments,
                                          analyzeByDefault: true)
        case "detect_hls_ads":
            let url = try httpURL(arguments["url"], field: "url")
            let headers = arguments["headers"] as? [String: String] ?? [:]
            return try await inspectHLS(url, headers: headers, timeout: probeTimeout(arguments))
        default: return nil
        }
    }

    private func sourceHealth() async -> [String: Any] {
        let sources = await mediaSourceManager.activeMediaSources().filter(OnlineSourcePlan.supports)
        let stats = await mediaSourceManager.discovery.statistics()
        let now = Date()
        let rows: [[String: Any]] = sources.map { source in
            let score = stats[source.mediaSourceId]
            return [
                "sourceId": source.mediaSourceId, "name": source.displayName, "tier": source.tier,
                "searches": score?.searches ?? 0, "hits": score?.hits ?? 0, "errors": score?.searchErrors ?? 0,
                "searchMs": Int((score?.searchLatency ?? 0) * 1000),
                "ready": score?.ready ?? 0, "playbackFailures": score?.failures ?? 0,
                "readyMs": Int((score?.latency ?? 0) * 1000),
                "challenges": score?.challenges ?? 0, "prompts": score?.prompts ?? 0,
                "verificationCooldown": score?.cooling(at: now) ?? false,
                "retryInSeconds": score?.retrySeconds(at: now) ?? 0,
            ]
        }
        return ["count": rows.count, "distinctRules": OnlineSourcePlan.representatives(sources).count,
                "sources": rows]
    }

    private func startDiagnostics(_ args: [String: Any]) async throws -> [String: Any] {
        guard let raw = args["keywords"] as? [String], (1...3).contains(raw.count) else {
            throw DiagnosticError("请提供 1 至 3 个检索标题")
        }
        let titles = raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard titles.allSatisfy({ (1...100).contains($0.count) }), Set(titles).count == titles.count else {
            throw DiagnosticError("检索标题需要非空、互不重复且最多 100 个字符")
        }
        let episode = try string(args["episodeSort"] ?? "1", field: "episodeSort")
        var sources = await mediaSourceManager.activeMediaSources().filter(OnlineSourcePlan.supports)
        if let requested = args["sourceIds"] {
            guard let ids = requested as? [String], !ids.isEmpty else {
                throw DiagnosticError("sourceIds 需要包含已启用的在线源 ID")
            }
            let wanted = Set(ids)
            sources = sources.filter { wanted.contains($0.mediaSourceId) }
            guard wanted.count == sources.count else { throw DiagnosticError("存在未知或未启用的在线源") }
        }
        guard (1...250).contains(sources.count) else { throw DiagnosticError("每批需选择 1 至 250 个在线源") }
        let resolve = args["resolve"] as? Bool == true
        let maxRoutes = bounded(args["maxRoutes"], default: 3, max: 4)
        let width = bounded(args["concurrency"], default: resolve ? 2 : 4, max: resolve ? 2 : 6)
        guard diagnosticTask == nil else { throw DiagnosticError("已有批量检测在运行，请先查询进度") }
        let id = UUID().uuidString
        diagnosticID = id
        diagnosticRows = []
        diagnosticStatus = "running"
        diagnosticTotal = titles.count * sources.count
        let selected = sources
        diagnosticTask = Task { [weak self] in
            guard let self else { return }
            await self.runDiagnostics(id: id, titles: titles, episode: episode, sources: selected,
                                      resolve: resolve, width: width, maxRoutes: maxRoutes)
        }
        return ["jobId": id, "total": diagnosticTotal, "status": diagnosticStatus, "concurrency": width]
    }

    private func runDiagnostics(id: String, titles: [String], episode: String, sources: [any MediaSource],
                                resolve: Bool, width: Int, maxRoutes: Int) async {
        for title in titles {
            if Task.isCancelled { break }
            let query = MediaFetchRequest(subjectId: 0, subjectNames: [title], episodeSort: episode, episodeEp: episode)
            await withTaskGroup(of: Void.self) { group in
                for (index, source) in sources.enumerated() {
                    if index >= width { await group.next() }
                    guard !Task.isCancelled else { break }
                    group.addTask { await self.checkDiagnosticSource(source, query: query, resolve: resolve, id: id, maxRoutes: maxRoutes) }
                }
            }
        }
        guard diagnosticID == id else { return }
        diagnosticStatus = Task.isCancelled ? "cancelled" : "completed"
        diagnosticTask = nil
    }

    private func checkDiagnosticSource(_ source: any MediaSource, query: MediaFetchRequest, resolve: Bool, id: String,
                                       maxRoutes: Int) async {
        guard !Task.isCancelled else { return }
        let began = Date()
        var row: [String: Any] = ["sourceId": source.mediaSourceId, "name": source.displayName,
                                  "keyword": query.subjectNames.first ?? "", "episodeSort": query.episodeSort]
        do {
            let found = try await source.fetch(query: query)
            try Task.checkCancellation()
            row["searchMs"] = Int(Date().timeIntervalSince(began) * 1000)
            let hits = found.filter { matchesEpisode($0.media, query: query) }
            let exact = hits.filter { $0.kind == .exact }
            row["items"] = found.count
            row["episodeMatches"] = hits.count
            row["exactMatches"] = exact.count
            row["status"] = found.isEmpty ? "empty" : hits.isEmpty ? "noEpisode" : exact.isEmpty ? "fuzzy" : "matched"
            if resolve, !exact.isEmpty {
                let start = Date()
                var seen = Set<ResourceLocation>()
                var attempts: [[String: Any]] = []
                for match in exact where seen.insert(match.media.download).inserted {
                    try Task.checkCancellation()
                    let trace = StreamTimings()
                    let index = attempts.count + 1
                    var attempt: [String: Any] = ["route": index]
                    let status: String
                    var reason: String?
                    do {
                        let video = try await OnlinePlayback.resolve(match.media, source: source, timings: trace)
                        let usable = try await OnlinePlayback.probe(video, timings: trace)
                        status = usable ? "streamReachable" : "streamUnavailable"
                    } catch WebVideoExtractionError.regionRestricted {
                        status = "regionRestricted"
                    } catch WebVideoExtractionError.captchaRequired(_) {
                        status = "verificationRequired"
                    } catch {
                        try Task.checkCancellation()
                        status = "resolutionFailed"
                        reason = diagnosticFailure(error)
                    }
                    let times = trace.snapshot
                    attempt["status"] = status
                    attempt["reason"] = reason
                    attempt["timings"] = times
                    attempts.append(attempt)
                    row["status"] = status
                    row["reason"] = reason
                    row["httpStatus"] = times["streamHTTP"]
                    row["timings"] = times
                    let report = "source=\(source.mediaSourceId) route=\(index) status=\(status) \(trace.summary)"
                    if status == "streamReachable" {
                        row["winningRoute"] = index
                        logger.info("线路探测通过 \(report)")
                        break
                    }
                    logger.error("线路探测未通过 \(report) reason=\(reason ?? "-")")
                    if attempts.count >= maxRoutes || status == "verificationRequired" || status == "regionRestricted" || reason == "HTTP 429"
                        || times["pageHTTP"] == 429 || times["streamHTTP"] == 429 { break }
                }
                row["routes"] = attempts
                row["resolveAndProbeMs"] = Int(Date().timeIntervalSince(start) * 1000)
            }
        } catch {
            row["searchMs"] = Int(Date().timeIntervalSince(began) * 1000)
            row["status"] = "searchFailed"
            row["reason"] = diagnosticFailure(error)
        }
        guard !Task.isCancelled, diagnosticID == id else { return }
        diagnosticRows.append(row)
    }

    private func diagnosticFailure(_ error: any Error) -> String {
        if MediaRateLimit.matching(error) != nil { return "HTTP 429" }
        if case AniHTTPError.httpError(let status, _, _) = error { return "HTTP \(status)" }
        if case AniHTTPError.allServersFailed(_, let status) = error {
            return status.map { "HTTP \($0)" } ?? "apiUnavailable"
        }
        if case WebVideoExtractionError.captchaRequired(_) = error { return "verificationRequired" }
        if case WebVideoExtractionError.regionRestricted = error { return "regionRestricted" }
        if case WebVideoExtractionError.timedOut = error { return "timeout" }
        if let url = error as? URLError {
            switch url.code {
            case .timedOut: return "timeout"
            case .appTransportSecurityRequiresSecureConnection: return "ATS"
            case .httpTooManyRedirects: return "redirectLoop"
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                 .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid: return "TLS"
            default: return "URL \(url.errorCode)"
            }
        }
        return "other"
    }

    private func diagnosticsPage(_ args: [String: Any], cancel: Bool) throws -> [String: Any] {
        guard let id = args["jobId"] as? String, !id.isEmpty, id == diagnosticID else {
            throw DiagnosticError("任务 ID 无效或结果已被下一批检测替换")
        }
        if cancel, let task = diagnosticTask {
            diagnosticStatus = "cancelling"
            task.cancel()
        }
        let offset = min(diagnosticRows.count, max(0, args["offset"] as? Int ?? 0))
        let limit = bounded(args["limit"], default: 30, max: 100)
        let page = Array(diagnosticRows.dropFirst(offset).prefix(limit))
        let summary = Dictionary(grouping: diagnosticRows, by: { $0["status"] as? String ?? "unknown" }).mapValues(\.count)
        return ["jobId": id, "status": diagnosticStatus, "total": diagnosticTotal,
                "completed": diagnosticRows.count, "counts": summary, "nextOffset": offset + page.count, "results": page]
    }


    private func searchSubjects(_ args: [String: Any]) async throws -> [String: Any] {
        let query = try string(args["query"], field: "query")
        let limit = bounded(args["limit"], default: 10, max: 30)
        let offset = max(0, args["offset"] as? Int ?? 0)
        let results = try await diagnosticAPI.subjects.searchSubjects(q: query, offset: offset, limit: limit)
        var items: [[String: Any]] = []
        for subject in results.items.prefix(limit) {
            var item: [String: Any] = [
                "subjectId": subject.id, "name": subject.name, "nameCn": subject.nameCn, "airDate": subject.airDate,
            ]
            if args["includeEpisodes"] as? Bool == true {
                do {
                    let detail = try await diagnosticAPI.subjects.getSubject(subjectId: subject.id)
                    item["episodes"] = detail.episodes.map(episodeInfo)
                } catch {
                    try Task.checkCancellation()
                    item["episodesError"] = error.localizedDescription
                }
            }
            items.append(item)
        }
        return ["ok": true, "subjects": items]
    }

    private func getSubjectEpisodes(_ args: [String: Any]) async throws -> [String: Any] {
        let id = try positiveID(args["subjectId"], field: "subjectId")
        let subject = try await diagnosticAPI.subjects.getSubject(subjectId: id)
        return ["ok": true, "subjectId": id, "name": subject.name, "nameCn": subject.nameCn,
                "episodes": subject.episodes.map(episodeInfo)]
    }

    private func getTrends(_ args: [String: Any]) async throws -> [String: Any] {
        let trends = try await diagnosticAPI.trends.getTrends().trendingSubjects
        let limit = args["limit"] as? Int ?? 20
        let subjects = trends.prefix(limit > 0 ? limit : trends.count).enumerated().map { index, subject in
            ["rank": index + 1, "subjectId": subject.bangumiId, "nameCn": subject.nameCn] as [String: Any]
        }
        return ["ok": true, "subjects": subjects]
    }

    private func episodeInfo(_ episode: AniEpisodeCollection) -> [String: Any] {
        var entry: [String: Any] = [
            "episodeId": episode.episodeId, "sort": episode.sort, "type": episode.type.rawValue,
            "name": episode.name, "nameCn": episode.nameCn,
        ]
        entry["ep"] = episode.ep
        entry["airDate"] = episode.airdate
        return entry
    }

    private func episodeQuery(_ args: [String: Any]) async throws -> MediaFetchRequest {
        let id = try positiveID(args["subjectId"], field: "subjectId")
        let episodeID = try positiveID(args["episodeId"], field: "episodeId")
        let subject = try await diagnosticAPI.subjects.getSubject(subjectId: id)
        guard let episode = subject.episodes.first(where: { $0.episodeId == episodeID }) else {
            throw DiagnosticError("episodeId 不属于指定的 subjectId")
        }
        var seen = Set<String>()
        let names = ([subject.nameCn, subject.name] + subject.aliases)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        return MediaFetchRequest(
            subjectId: Int(id), subjectNames: names, episodeSort: episode.sort,
            episodeEp: episode.ep, episodeName: episode.nameCn.isEmpty ? episode.name : episode.nameCn
        )
    }

    private func validateSelector(_ args: [String: Any]) throws -> [String: Any] {
        let entries = try selectorEntries(args["config"])
        let results: [[String: Any]] = entries.enumerated().map { index, entry in
            do {
                let source = try makeSelector(entry)
                let errors = source.configurationIssues()
                return ["index": index, "name": source.displayName, "ok": errors.isEmpty, "errors": errors]
            } catch {
                return ["index": index, "ok": false, "errors": [error.localizedDescription]]
            }
        }
        return ["ok": results.allSatisfy { $0["ok"] as? Bool == true }, "configs": results]
    }

    private func runSelectorStep(_ args: [String: Any]) async throws -> [String: Any] {
        let step = try string(args["step"], field: "step")
        var result: [String: Any] = ["ok": true, "step": step]
        switch step {
        case "searchSubjects":
            let source = try selector(args["config"])
            let keyword = try string(args["keyword"], field: "keyword")
            guard let page = try await source.fetchSearchPage(keyword: keyword) else {
                throw DiagnosticError("搜索词处理后为空")
            }
            result.merge(pageInfo(page.response, text: page.text, maxLength: pageLimit(args))) { _, value in value }
        case "selectSubjects":
            let source = try selector(args["config"])
            let (text, _) = try await selectorPage(source, args: args, subjectPage: false)
            result["subjects"] = try source.parseSearchHTML(text).prefix(100).map(subjectInfo)
        case "searchEpisodes":
            let url = try httpURL(args["url"], field: "url")
            if let rawConfig = args["config"] {
                let source = try selector(rawConfig)
                let page = try await source.fetchPage(at: url.absoluteString)
                result.merge(pageInfo(page.response, text: page.text, maxLength: pageLimit(args))) { _, value in value }
            } else {
                let response = try await diagnosticHTTPClient.send(AniHTTPRequest(
                    pathOrURL: url.absoluteString, useAniServerFailover: false, attachInstallID: false, timeout: 15
                ))
                let text = String(data: response.body, encoding: .utf8)
                result.merge(pageInfo(response, text: text, maxLength: pageLimit(args))) { _, value in value }
            }
        case "selectEpisodes":
            let source = try selector(args["config"])
            let (text, pageURL) = try await selectorPage(source, args: args, subjectPage: true)
            let subjectName = args["subjectName"] as? String ?? source.displayName
            let episodes = try source.parseSubjectHTML(text, subjectName: subjectName, pageURL: pageURL)
            result["episodes"] = episodes.prefix(200).map(mediaInfo)
        case "selectMedia":
            guard let episodes = args["episodes"] as? [[String: Any]], let query = args["query"] as? [String: Any] else {
                throw DiagnosticError("需要 episodes 数组和 query 对象")
            }
            let sort = try string(query["episodeSort"], field: "query.episodeSort")
            let ep = query["episodeEp"] as? String
            let source = try args["config"].map { try selector($0) }
            let matches = try episodes.filter { item in
                let name = try string(item["name"], field: "episodes.name")
                _ = try httpURL(item["playUrl"], field: "episodes.playUrl")
                let range: EpisodeRange
                if let parsedSort = item["episodeSort"] as? String {
                    range = EpisodeRange.parse(fromEpisodeName: parsedSort)
                } else {
                    range = source?.parseEpisodeRange(from: name) ?? EpisodeRange.parse(fromEpisodeName: name)
                }
                return range.matches(episodeSort: sort, episodeEp: ep)
            }
            result["medias"] = Array(matches.prefix(100))
        case "matchWebVideo":
            let source = try selector(args["config"])
            let url = try httpURL(args["url"], field: "url")
            let matcher = WebVideoURLMatcher(pattern: source.config.matchVideoRegex)
            let matched = matcher.extractURL(from: url.absoluteString)
            result["matched"] = matched != nil
            result["videoUrl"] = matched
        case "extractVideo":
            let url = try httpURL(args["url"], field: "url")
            let config = try args["config"].map { try selector($0).config }
            let video = try await OnlinePlayback.extract(url, config: config)
            result["videoUrl"] = video.streamURL.absoluteString
            if args["probeResolvedVideo"] as? Bool == true {
                result["probe"] = try await probeHTTPVideo(video.streamURL, headers: video.headers, timeout: probeTimeout(args))
            }
        default: throw DiagnosticError("未知 Selector 步骤：\(step)")
        }
        return result
    }

    private func resolveSelectorEpisode(_ args: [String: Any]) async throws -> [String: Any] {
        let source = try selector(args["config"])
        let query = try await episodeQuery(args)
        let keywordLimit = 4
        let pageLimit = bounded(args["maxSubjectsPerName"], default: 3, max: 8)
        let requestedURLs = Set(args["subjectUrls"] as? [String] ?? [])
        let listOnly = args["listSubjectsOnly"] as? Bool ?? false
        var trace: [[String: Any]] = []
        var visited = Set<String>()
        var seen = Set<String>()
        var subjects: [BrowsableSubject] = []
        var candidates: [AniMediaItem] = []
        for keyword in query.subjectNames.prefix(keywordLimit) {
            var stage = "searchSubjects"
            do {
                guard let page = try await source.fetchSearchPage(keyword: keyword) else { continue }
                trace.append(["step": stage, "keyword": keyword, "status": page.response.statusCode])
                let text = try checkedPageText(page.response, text: page.text)
                stage = "selectSubjects"
                let parsed = try source.parseSearchHTML(text)
                trace.append(["step": stage, "keyword": keyword, "count": parsed.count])
                subjects += parsed.filter { seen.insert($0.url).inserted }.prefix(100)
                if listOnly { continue }

                let selected: [BrowsableSubject]
                if requestedURLs.isEmpty {
                    selected = MediaTitleMatcher.rankSubjects(parsed, against: query.subjectNames, limit: pageLimit).map(\.0)
                } else {
                    selected = Array(parsed.filter { subject in
                        requestedURLs.contains(subject.url) || URL(string: subject.url).map {
                            requestedURLs.contains($0.path + ($0.query.map { "?\($0)" } ?? ""))
                        } == true
                    }.prefix(12))
                }

                for subject in selected where visited.insert(subject.url).inserted {
                    stage = "searchEpisodes"
                    do {
                        let page = try await source.fetchPage(at: subject.url)
                        trace.append(["step": stage, "subjectUrl": subject.url, "status": page.response.statusCode])
                        let text = try checkedPageText(page.response, text: page.text)
                        stage = "selectEpisodes"
                        let episodes = try source.parseSubjectHTML(
                            text, subjectName: subject.name, pageURL: page.response.finalURL ?? URL(string: subject.url)
                        )
                        trace.append(["step": stage, "subjectUrl": subject.url, "count": episodes.count])
                        let matches = episodes.filter { matchesEpisode($0, query: query) }
                        candidates += matches
                        trace.append(["step": "selectMedia", "subjectUrl": subject.url, "count": matches.count])
                    } catch {
                        try Task.checkCancellation()
                        trace.append(["step": stage, "subjectUrl": subject.url, "error": error.localizedDescription])
                    }
                }
                if requestedURLs.isEmpty, !candidates.isEmpty { break }
            } catch {
                try Task.checkCancellation()
                trace.append(["step": stage, "keyword": keyword, "error": error.localizedDescription])
            }
        }
        var mediaIDs = Set<String>()
        candidates = candidates.filter { mediaIDs.insert($0.mediaId).inserted }
        let inspect = args["extractVideo"] as? Bool ?? true
        let probe = args["probeVideo"] as? Bool ?? true
        let extraction = inspect && !listOnly
            ? try await testCandidates(candidates, source: source, args: args, probe: probe,
                                       firstSuccess: args["extractMode"] as? String != "all_channels")
            : []
        let ok = listOnly ? !subjects.isEmpty : inspect ? extraction.contains { $0["ok"] as? Bool == true } : !candidates.isEmpty
        return ["ok": ok, "trace": trace, "subjects": subjects.map(subjectInfo),
                "medias": candidates.prefix(100).map(mediaInfo), "channels": extraction]
    }

    private func testEpisodeSource(_ args: [String: Any]) async throws -> [String: Any] {
        let source = try await diagnosticSource(args)
        let clock = StreamTimings()
        var output: [String: Any] = ["sourceId": source.mediaSourceId, "sourceName": source.displayName]
        let query: MediaFetchRequest
        do {
            query = try await episodeQuery(args)
        } catch let input as DiagnosticError {
            throw input
        } catch {
            try Task.checkCancellation()
            output["episodeQueryMs"] = clock.elapsed
            output["failureStage"] = "episode"
            output["error"] = diagnosticFailure(error)
            output["retryAfterSeconds"] = MediaRateLimit.matching(error)?.seconds
            output["ok"] = false
            return output
        }
        let searchStart = clock.elapsed
        output["episodeQueryMs"] = searchStart
        let timeout = min(60_000, max(1_000, args["fetchTimeoutMillis"] as? Int ?? 30_000))
        let found: [MediaMatch]
        do {
            found = try await withThrowingTaskGroup(of: [MediaMatch].self) { group in
                group.addTask { try await source.fetch(query: query) }
                group.addTask {
                    try await Task.sleep(for: .milliseconds(timeout))
                    throw URLError(.timedOut)
                }
                defer { group.cancelAll() }
                return try await group.next() ?? []
            }
        } catch {
            try Task.checkCancellation()
            output["searchMs"] = clock.elapsed - searchStart
            output["failureStage"] = "search"
            output["error"] = diagnosticFailure(error)
            output["retryAfterSeconds"] = MediaRateLimit.matching(error)?.seconds
            output["ok"] = false
            return output
        }
        try Task.checkCancellation()
        output["searchMs"] = clock.elapsed - searchStart
        let limit = bounded(args["maxCandidates"], default: 10, max: 50)
        let episodeMatches = found.map(\.media).filter { matchesEpisode($0, query: query) }
        let requestedChannel = (args["channel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let matches = episodeMatches.filter { requestedChannel.isEmpty || $0.properties.alliance == requestedChannel }
        output["totalItems"] = found.count
        output["matchedEpisodeItems"] = episodeMatches.count
        output["availableChannels"] = Array(Set(episodeMatches.map(\.properties.alliance))).sorted()
        output["selectedItems"] = matches.count
        output["medias"] = matches.prefix(limit).map(mediaInfo)
        if matches.isEmpty {
            output["failureStage"] = "match"
            output["error"] = episodeMatches.isEmpty ? "episodeUnavailable" : "channelUnavailable"
        }
        switch source.kind {
        case .bitTorrent, .localCache:
            output["ok"] = !matches.isEmpty
            output["verification"] = "episodeMatch"
        default:
            let channels = try await testCandidates(Array(matches.prefix(limit)), source: source, args: args, probe: true)
            output["channels"] = channels
            output["ok"] = channels.contains { $0["ok"] as? Bool == true }
        }
        return output
    }

    private func testResourcePage(_ args: [String: Any]) async throws -> [String: Any] {
        let page = try httpURL(args["pageUrl"], field: "pageUrl")
        let source: (any MediaSource)? = if args["mediaSource"] != nil || args["sourceId"] != nil {
            try await diagnosticSource(args)
        } else {
            nil
        }
        let config = (source as? SelectorMediaSource)?.config
        let video = try await OnlinePlayback.extract(page, config: config)
        let probe = try await probeHTTPVideo(video.streamURL, headers: video.headers, timeout: probeTimeout(args))
        return ["ok": probe["ok"] as? Bool ?? false, "videoUrl": video.streamURL.absoluteString, "probe": probe]
    }

    private func testCandidates(
        _ items: [AniMediaItem], source: any MediaSource, args: [String: Any], probe: Bool, firstSuccess: Bool = false
    ) async throws -> [[String: Any]] {
        let limit = bounded(args["maxCandidatesToExtract"] ?? args["maxCandidates"], default: 3, max: 8)
        var results: [[String: Any]] = []
        for item in items.prefix(limit) {
            try Task.checkCancellation()
            var entry = mediaInfo(item)
            let timings = StreamTimings()
            var stage = "resolve"
            do {
                let video = try await OnlinePlayback.resolve(item, source: source, timings: timings, timeout: .seconds(20))
                entry["timings"] = timings.snapshot
                entry["videoUrl"] = video.streamURL.absoluteString
                if probe {
                    stage = "probe"
                    var availability = try await inspectVideo(video, args: args, analyzeByDefault: false, media: item)
                    entry["playback"] = availability.removeValue(forKey: "playback")
                    entry["hls"] = availability.removeValue(forKey: "hls")
                    entry["ok"] = availability["ok"] as? Bool ?? false
                    entry["failureStage"] = availability.removeValue(forKey: "failureStage")
                    entry["retryAfterSeconds"] = availability["retryAfterSeconds"]
                    entry["error"] = availability["error"]
                    if let httpOK = availability["httpOK"] {
                        availability["ok"] = httpOK
                        entry["probe"] = availability
                    }
                } else {
                    entry["ok"] = true
                }
            } catch {
                try Task.checkCancellation()
                entry["ok"] = false
                entry["failureStage"] = stage
                entry["timings"] = timings.snapshot
                if let limit = MediaRateLimit.matching(error) {
                    entry["retryAfterSeconds"] = limit.seconds
                    entry["error"] = "HTTP 429"
                    results.append(entry)
                    break
                }
                entry["error"] = diagnosticFailure(error)
            }
            results.append(entry)
            if entry["retryAfterSeconds"] != nil || (entry["probe"] as? [String: Any])?["status"] as? Int == 429
                || (entry["playback"] as? [String: Any])?["issue"] as? String == "http_429" { break }
            if firstSuccess, entry["ok"] as? Bool == true { break }
        }
        return results
    }

    private func inspectVideo(_ video: ExtractedWebVideo, args: [String: Any], analyzeByDefault: Bool,
                              media: AniMediaItem? = nil) async throws
        -> [String: Any]
    {
        let analyze = args["analyze"] as? Bool ?? analyzeByDefault
        var result: [String: Any] = [:]
        if !analyze || media == nil || args["probeVideo"] as? Bool != false {
            do {
                result = try await probeHTTPVideo(video.streamURL, headers: video.headers, timeout: probeTimeout(args))
            } catch let limit as MediaRateLimit {
                return ["ok": false, "failureStage": "probe", "error": "HTTP 429", "retryAfterSeconds": limit.seconds]
            } catch {
                try Task.checkCancellation()
                guard analyze else { throw error }
                result = ["httpError": diagnosticFailure(error), "ok": false]
            }
            result["httpOK"] = result["ok"]
            if result["status"] as? Int == 429 {
                result["failureStage"] = "probe"
                result["error"] = "HTTP 429"
                return result
            }
            if !analyze && result["ok"] as? Bool != true { result["failureStage"] = "probe" }
        }
        guard analyze else { return result }
        let seconds = bounded(args["playSeconds"], default: analyzeByDefault ? 5 : 3, max: 15)
        let engine = (args["engine"] as? String ?? (analyzeByDefault ? "avplayer" : "mpv")).lowercased()
        let selected: PlayerEngineKind
        switch engine {
        case "mpv": selected = .mpv
        case "avplayer": selected = .avPlayer
        default: throw DiagnosticError("engine must be mpv or avplayer")
        }
        var url = video.streamURL
        var localProxy: LocalHLSProxyServer?
        defer { if let localProxy { Task { await localProxy.stop() } } }
        if let media, url.pathExtension.lowercased() == "m3u8" {
            let mode = await diagnosticFilteringMode()
            let proxy = LocalHLSProxyServer()
            localProxy = proxy
            let prep = StreamTimings()
            var hls: [String: Any] = ["mode": mode.rawValue]
            do {
                let prepared = try await OnlinePlayback.prepare(video, mediaTags: media.tags, mode: mode,
                                                                 proxy: proxy, timings: prep)
                url = prepared.url
                hls["removedSegments"] = prepared.removedSegments
            } catch let limit as MediaRateLimit {
                result["ok"] = false
                result["failureStage"] = "hls"
                result["error"] = "HTTP 429"
                result["retryAfterSeconds"] = limit.seconds
            }
            hls["prepareMs"] = prep.elapsed
            for (name, value) in prep.snapshot { hls[name] = value }
            result["hls"] = hls
            if result["failureStage"] != nil { return result }
        }
        let playback = try await AniMCPVideoProbe.play(url, headers: video.headers, seconds: seconds, engine: selected)
        result["playback"] = playback.json
        result["ok"] = playback.ok
        if !playback.ok {
            result["failureStage"] = "playback"
            if playback.issue == "http_429" {
                let limit = MediaRateLimit()
                await limit.record(for: video.streamURL, redirectedTo: nil)
                result["retryAfterSeconds"] = limit.seconds
                result["error"] = "HTTP 429"
            }
        }
        return result
    }

    private func selector(_ raw: Any?) throws -> SelectorMediaSource {
        let entries = try selectorEntries(raw)
        guard entries.count == 1 else { throw DiagnosticError("此工具需要一份 Selector 配置") }
        return try makeSelector(entries[0])
    }

    private func selectorEntries(_ raw: Any?) throws -> [[String: Any]] {
        let object: Any
        if let json = raw as? String {
            object = try JSONSerialization.jsonObject(with: Data(json.utf8))
        } else if let raw {
            object = raw
        } else {
            throw DiagnosticError("缺少 config")
        }
        if let entries = object as? [[String: Any]], !entries.isEmpty { return entries }
        guard let entry = object as? [String: Any] else { throw DiagnosticError("config 必须是 JSON 对象或数组") }
        if let items = entry["mediaSources"] as? [[String: Any]]
            ?? (entry["exportedMediaSourceDataList"] as? [String: Any])?["mediaSources"] as? [[String: Any]] {
            let entries = items.filter { ($0["factoryId"] as? String) == "web-selector" }
            guard !entries.isEmpty else { throw DiagnosticError("订阅未包含 Selector 数据源") }
            return entries
        }
        return [entry]
    }

    private func makeSelector(_ entry: [String: Any]) throws -> SelectorMediaSource {
        if entry["searchURLTemplate"] != nil {
            let config = try JSONDecoder().decode(
                SelectorMediaSourceConfig.self, from: JSONSerialization.data(withJSONObject: entry)
            )
            return SelectorMediaSource(mediaSourceId: "mcp-selector", displayName: "Selector", config: config,
                                       httpClient: diagnosticHTTPClient)
        }
        let exported: [String: Any]
        if entry["factoryId"] != nil {
            exported = entry
        } else {
            let arguments = entry["searchConfig"] != nil ? entry : ["searchConfig": entry]
            exported = ["factoryId": "web-selector", "arguments": arguments]
        }
        guard let source = try makeSource(exported) as? SelectorMediaSource else {
            throw DiagnosticError("配置不是受支持的 Selector 数据源")
        }
        return source
    }

    private func makeSource(_ entry: [String: Any]) throws -> any MediaSource {
        var entry = entry
        if let arguments = entry["arguments"] as? String {
            entry["arguments"] = try JSONSerialization.jsonObject(with: Data(arguments.utf8))
        }
        if let id = entry["mediaSourceId"] as? String { entry["id"] = id }
        let data = try JSONSerialization.data(withJSONObject: ["mediaSources": [entry]])
        let parsed = try SubscriptionPayloadParser.parse(data: data, subscriptionId: "mcp-diagnostic")
        guard let record = parsed.instances.first else {
            throw DiagnosticError("不支持此数据源配置，或配置缺少有效的 arguments")
        }
        return MediaSourceManager.makeSource(from: record, httpClient: diagnosticHTTPClient)
    }

    private func diagnosticSource(_ args: [String: Any]) async throws -> any MediaSource {
        let entry = args["mediaSource"] as? [String: Any]
        if let entry, entry["arguments"] != nil { return try makeSource(entry) }
        let id = args["sourceId"] as? String ?? entry?["mediaSourceId"] as? String
        let factoryID = entry?["factoryId"] as? String
        let active = await mediaSourceManager.activeMediaSources()
        if let id, let source = active.first(where: { $0.mediaSourceId == id }) { return source }
        if id == nil, let factoryID {
            let records = await mediaSourceManager.snapshot().instances.filter { $0.enabled && $0.factoryId == factoryID }
            if records.count == 1, let record = records.first {
                return MediaSourceManager.makeSource(from: record, httpClient: diagnosticHTTPClient)
            }
        }
        throw DiagnosticError("请提供已启用数据源的 sourceId，或提供含 factoryId 和 arguments 的 mediaSource")
    }

    private func selectorPage(_ source: SelectorMediaSource, args: [String: Any], subjectPage: Bool) async throws
        -> (text: String, url: URL?)
    {
        let address = args["url"] ?? args["subjectUrl"]
        if let html = args["html"] as? String {
            return (html, try address.map { try httpURL($0, field: "subjectUrl") })
        }
        let url = try httpURL(address, field: "url")
        let page = try await source.fetchPage(
            at: url.absoluteString, detectsCaptcha: subjectPage || source.config.subjectFormat != "json-path-indexed"
        )
        return (try checkedPageText(page.response, text: page.text), page.response.finalURL ?? url)
    }

    private func checkedPageText(_ response: AniHTTPResponse, text: String?) throws -> String {
        guard response.isSuccess else { throw DiagnosticError("取页失败，HTTP \(response.statusCode)") }
        guard let text else { throw DiagnosticError("响应不是 UTF-8 文本") }
        return text
    }

    private func pageInfo(_ response: AniHTTPResponse, text: String?, maxLength: Int) -> [String: Any] {
        var info: [String: Any] = [
            "ok": response.isSuccess && text != nil, "status": response.statusCode, "bytes": response.body.count,
        ]
        info["url"] = response.finalURL?.absoluteString
        if let text {
            info["html"] = String(text.prefix(maxLength))
            info["truncated"] = text.count > maxLength
        }
        return info
    }

    private func subjectInfo(_ subject: BrowsableSubject) -> [String: String] {
        ["name": subject.name, "url": subject.url, "fullUrl": subject.url]
    }

    private func mediaInfo(_ item: AniMediaItem) -> [String: Any] {
        var result: [String: Any] = [
            "mediaId": item.mediaId, "name": item.properties.episodeName, "title": item.originalTitle,
            "channel": item.properties.alliance, "kind": item.kind.rawValue,
        ]
        switch item.episodeRange {
        case .single(let sort): result["episodeSort"] = sort
        case .range(let start, let end): result["episodeSort"] = "\(start)-\(end)"
        case .unknown: break
        }
        switch item.download {
        case .httpStreaming(let url, _), .webVideo(let url, _, nil): result["playUrl"] = url
        default: break
        }
        return result
    }

    private func matchesEpisode(_ item: AniMediaItem, query: MediaFetchRequest) -> Bool {
        item.episodeRange.matches(episodeSort: query.episodeSort, episodeEp: query.episodeEp)
    }

    private func string(_ value: Any?, field: String) throws -> String {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            throw DiagnosticError("\(field) 必须是非空字符串")
        }
        return text
    }

    private func positiveID(_ value: Any?, field: String) throws -> Int64 {
        guard let id = value as? Int64, id > 0 else { throw DiagnosticError("\(field) 必须是正整数") }
        return id
    }

    private func httpURL(_ value: Any?, field: String) throws -> URL {
        let text = try string(value, field: field)
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else {
            throw DiagnosticError("\(field) 必须是有效的 HTTP 或 HTTPS 地址")
        }
        return url
    }

    private func bounded(_ value: Any?, default fallback: Int, max upper: Int) -> Int {
        min(upper, max(1, value as? Int ?? fallback))
    }

    private func pageLimit(_ args: [String: Any]) -> Int {
        bounded(args["maxHtmlLength"], default: 40_000, max: 100_000)
    }

    private func probeTimeout(_ args: [String: Any]) -> TimeInterval {
        Double(min(30_000, max(1_000, args["probeTimeoutMillis"] as? Int ?? 15_000))) / 1_000
    }
}


extension AniMCPServer {
    private func probeHTTPVideo(_ url: URL, headers: [String: String], timeout: TimeInterval) async throws -> [String: Any] {
        let timings = StreamTimings()
        let (response, playableResource) = try await OnlinePlayback.inspect(
            ExtractedWebVideo(streamURL: url, headers: headers), timings: timings, timeout: timeout
        )
        let type = response.mimeType ?? ""
        let reachable = (200..<300).contains(response.statusCode)
        var result: [String: Any] = [
            "ok": playableResource, "reachable": reachable, "status": response.statusCode,
            "contentType": type, "url": response.url?.absoluteString ?? url.absoluteString,
        ]
        result["retryAfterSeconds"] = timings.snapshot["retryAfterSeconds"]
        result["probeMs"] = timings.snapshot["probeMs"]
        if let range = response.value(forHTTPHeaderField: "Content-Range") {
            result["contentRange"] = range
            result["contentLength"] = range.split(separator: "/").last.flatMap { Int64($0) }
        } else {
            result["contentLength"] = response.value(forHTTPHeaderField: "Content-Length").flatMap(Int64.init)
        }
        return result
    }

    private func inspectHLS(_ url: URL, headers: [String: String], timeout: TimeInterval) async throws -> [String: Any] {
        var next = url
        var requestHeaders = headers
        var visited = Set<URL>()
        var playlists: [String] = []
        for _ in 0..<4 {
            guard visited.insert(next).inserted else { throw DiagnosticError("HLS 播放列表出现循环引用") }
            let (response, data) = try await diagnosticHTTP(
                next, headers: requestHeaders, timeout: timeout, byteLimit: 1_048_577
            )
            guard (200..<300).contains(response.statusCode), data.count <= 1_048_576,
                  let text = String(data: data, encoding: .utf8),
                  text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#EXTM3U") else {
                throw DiagnosticError("无法读取有效的 HLS 播放列表（HTTP \(response.statusCode)，上限 1 MiB）")
            }
            let base = response.url ?? next
            playlists.append(base.absoluteString)
            let filtered = HLSManifestFilter.analyzePlaylist(manifest: text, baseURL: base, filterAds: true)
            if text.contains("#EXT-X-STREAM-INF:") {
                let lines = filtered.rewrittenManifest.split(whereSeparator: \.isNewline)
                var expectVariant = false
                var variant: String?
                for line in lines {
                    if line.hasPrefix("#EXT-X-STREAM-INF:") {
                        expectVariant = true
                    } else if expectVariant, !line.hasPrefix("#") {
                        variant = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
                        break
                    }
                }
                next = try httpURL(variant, field: "HLS variant")
                if !PlaybackRedirectPolicy.sameOrigin(url, next) {
                    requestHeaders = requestHeaders.filter { !PlaybackRedirectPolicy.isCredentialHeader($0.key) }
                }
                continue
            }
            let groups = filtered.suspectedAdGroups.map { group in
                ["startSeconds": group.startSeconds, "durationSeconds": group.durationSeconds,
                 "segmentCount": group.segmentCount] as [String: Any]
            }
            return ["ok": true, "playlists": playlists, "playlistUrl": base.absoluteString, "suspectedAdGroups": groups,
                    "removedSegments": filtered.removedSegments, "hasSuspectedAds": filtered.removedSegments > 0,
                    "filter": "Animeko Swift HLSManifestFilter"]
        }
        throw DiagnosticError("HLS 主播放列表嵌套过深")
    }

    private func diagnosticHTTP(
        _ url: URL, headers: [String: String], timeout: TimeInterval, byteLimit: Int
    ) async throws -> (HTTPURLResponse, Data) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: configuration, delegate: PlaybackRedirectPolicy(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (body, raw) = try await session.bytes(for: request)
        guard let response = raw as? HTTPURLResponse else { throw DiagnosticError("缺少 HTTP 响应") }
        var data = Data()
        if (200..<300).contains(response.statusCode) {
            for try await byte in body {
                data.append(byte)
                if data.count == byteLimit { break }
            }
        }
        return (response, data)
    }
}


extension AniMCPServer {
    static func diagnosticToolDefinitions() -> [[String: Any]] {
        func property(_ type: String, _ description: String) -> [String: Any] {
            ["type": type, "description": description]
        }
        func tool(_ name: String, _ description: String, _ fields: [String: Any] = [:],
                  required: [String] = []) -> [String: Any] {
            ["name": name, "description": description,
             "inputSchema": ["type": "object", "properties": fields, "required": required]]
        }

        let subjectID = property("integer", "Ani subjectId")
        let episodeID = property("integer", "Ani episodeId")
        let selector: [String: Any] = ["description": "Selector 配置对象或 JSON 字符串，可用 App 导出的官方配置"]
        let headers = property("object", "视频 HTTP 请求头，例如 Referer 和 User-Agent")
        let probeTimeout = property("integer", "单次 HTTP 探测超时毫秒数，默认 15000")
        let source = property("object", "数据源 factoryId、可选 mediaSourceId 及 arguments；也可直接用 sourceId")
        let sourceID = property("string", "已启用数据源的实例 ID")
        return [
            tool("get_source_health", "读取在线源检索、起播、验证、弹窗、暂停剩余时间和独立规则数。统计来自本机实际使用和自动巡检。"),
            tool("start_source_diagnostics", "启动只读批量检测并返回 jobId。默认逐个检测全部已启用的网页和 JSON 源，保留同名实例。仅保存最近一批，使用 get_source_diagnostics 轮询。", [
                "keywords": ["type": "array", "items": ["type": "string"], "minItems": 1, "maxItems": 3,
                             "description": "1 至 3 个不同番名"] as [String: Any],
                "episodeSort": property("string", "集数，默认 1"),
                "sourceIds": ["type": "array", "items": ["type": "string"], "description": "可选，指定在线源实例 ID 列表"] as [String: Any],
                "resolve": property("boolean", "默认关闭。开启后逐条解析精确匹配并探测视频流，返回分阶段耗时和验证状态。"),
                "maxRoutes": property("integer", "每个源最多检测 1 至 4 条不同线路，默认 3。成功、遇到验证或限流时结束该源。"),
                "concurrency": property("integer", "检索并发 1 至 6，默认 4。启用解析时最多 2。"),
            ], required: ["keywords"]),
            tool("get_source_diagnostics", "查询批量检测进度、分类统计和逐源结果。用 nextOffset 读取后续记录。", [
                "jobId": property("string", "任务 ID"), "offset": property("integer", "起始位置，默认 0"),
                "limit": property("integer", "每页条数，默认 30，最多 100"),
            ], required: ["jobId"]),
            tool("cancel_source_diagnostics", "取消指定批量检测，保留本批已完成的结果。", [
                "jobId": property("string", "任务 ID"),
            ], required: ["jobId"]),
            tool("search_subjects", "从 Ani API 搜索番剧，返回 subjectId，可同时取回剧集列表。", [
                "query": property("string", "番剧名称或关键词"), "limit": property("integer", "最多条目数，默认 10"),
                "offset": property("integer", "分页偏移量"),
                "includeEpisodes": property("boolean", "同时取回每条结果的剧集"),
            ], required: ["query"]),
            tool("get_subject_episodes", "按 subjectId 获取剧集 ID、集数和名称。", [
                "subjectId": subjectID,
            ], required: ["subjectId"]),
            tool("get_trends", "获取 Ani API 的热度排行。", [
                "limit": property("integer", "最多条目数，默认 20；0 或负值返回全部"),
            ]),
            tool("validate_selector_config", "离线检查 Swift Selector 的配置、CSS、JSONPath 和正则。", [
                "config": selector,
            ], required: ["config"]),
            tool("selector_run_step", "运行一个 Selector 步骤，支持离线 HTML 和真机 WebKit。", [
                "step": ["type": "string", "enum": ["searchSubjects", "selectSubjects", "searchEpisodes", "selectEpisodes",
                                                   "selectMedia", "matchWebVideo", "extractVideo"]],
                "config": selector, "keyword": property("string", "搜索词"),
                "url": property("string", "页面地址或待匹配的视频地址"),
                "subjectUrl": property("string", "番剧详情页地址"),
                "subjectName": property("string", "番剧名"),
                "html": property("string", "离线解析的 HTML，JSONPath 源可传原始 JSON"),
                "episodes": ["type": "array", "items": ["type": "object"],
                             "description": "selectEpisodes 的输出列表"],
                "query": property("object", "selectMedia 的目标集数，含 episodeSort 和可选 episodeEp"),
                "maxHtmlLength": property("integer", "最多返回的页面字符数"),
                "probeResolvedVideo": property("boolean", "extractVideo 后进行 HTTP 探测"),
                "probeTimeoutMillis": probeTimeout,
            ], required: ["step"]),
            tool("selector_resolve_episode", "用 iOS Selector 跑搜索到选集流程并返回逐步结果，可继续提取及探测视频。", [
                "subjectId": subjectID, "episodeId": episodeID, "config": selector,
                "maxSubjectsPerName": property("integer", "每个搜索词最多打开的详情页数量"),
                "subjectUrls": ["type": "array", "items": ["type": "string"], "description": "指定的搜索结果地址"],
                "listSubjectsOnly": property("boolean", "只列出匹配到的番剧"),
                "extractVideo": property("boolean", "提取最终视频地址，默认 true"),
                "probeVideo": property("boolean", "探测视频地址的 HTTP 响应，默认 true"),
                "maxCandidatesToExtract": property("integer", "最多解析的播放候选数量，默认 3"),
                "extractMode": ["type": "string", "enum": ["first_success", "all_channels"]],
                "probeTimeoutMillis": probeTimeout,
            ], required: ["subjectId", "episodeId", "config"]),
            tool("get_selector_engine_docs", "返回 Swift Selector 步骤说明及调用示例。"),
            tool("probe_video", "检查视频 URL，单独返回 HTTP 和静音试播结果。MPV 使用无画面的解码输出。", [
                "videoUrl": property("string", "最终 HTTP(S) 视频地址"), "headers": headers,
                "analyze": property("boolean", "实际试播，默认 true"),
                "engine": ["type": "string", "enum": ["avplayer", "mpv"], "default": "avplayer"] as [String: Any],
                "playSeconds": property("integer", "试播秒数，1 至 15，默认 5"),
                "probeTimeoutMillis": probeTimeout,
            ], required: ["videoUrl"]),
            tool("detect_hls_ads", "读取 HLS 主列表和首个媒体变体，报告 Swift 播放过滤器判定会移除的片段数。", [
                "url": property("string", "m3u8 地址"), "headers": headers, "probeTimeoutMillis": probeTimeout,
            ], required: ["url"]),
            tool("test_subject_episode_source", "检索指定剧集并按线路试播。episodeQueryMs 和 searchMs 分别记录剧集和源检索耗时，failureStage 标明失败阶段。", [
                "subjectId": subjectID, "episodeId": episodeID, "sourceId": sourceID, "mediaSource": source,
                "maxCandidates": property("integer", "最多验证的播放候选数量"),
                "channel": property("string", "仅测试名称匹配的线路，响应的 availableChannels 列出本集线路"),
                "probeVideo": property("boolean", "analyze=true 时是否先探测 HTTP，默认开启。关闭可按播放页流程直接试播。"),
                "fetchTimeoutMillis": property("integer", "数据源检索超时毫秒数"),
                "analyze": property("boolean", "使用解析得到的请求头静音试播，默认关闭。MPV 测试不呈现画面。"),
                "engine": ["type": "string", "enum": ["mpv", "avplayer"], "default": "mpv"] as [String: Any],
                "playSeconds": property("integer", "试播秒数，1 至 15，默认 3"),
                "probeTimeoutMillis": probeTimeout,
            ], required: ["subjectId", "episodeId"]),
            tool("test_resource_page_url", "在真机 WebKit 内解析播放页并探测最终视频地址。", [
                "pageUrl": property("string", "播放页 URL"), "sourceId": sourceID, "mediaSource": source,
                "probeTimeoutMillis": probeTimeout,
            ], required: ["pageUrl"]),
        ]
    }

    private static let selectorGuide = """
    # Swift Selector 诊断步骤

    1. 用 validate_selector_config 离线检查配置。支持 Swift 原生配置、官方导出的单源和订阅 JSON。
    2. 用 search_subjects 和 get_subject_episodes 获取番剧和剧集 ID。
    3. 用 selector_resolve_episode 跑完整流程，trace 会记录每个步骤的 HTTP 状态、解析数量或报错。
    4. 用 selector_run_step 逐步排查。
       - searchSubjects 传 config、keyword，返回搜索响应。
       - selectSubjects 传 config 及 url 或 html，调试搜索结果。
       - searchEpisodes 传 url，可附带 config 使用源请求头。
       - selectEpisodes 传 config 及 url 或 html，获取线路和剧集。
       - selectMedia 传 episodes、query.episodeSort 及可选 query.episodeEp，检查目标集的筛选结果。
       - matchWebVideo 传 config、url，检查视频正则。
       - extractVideo 传 url 和可选 config，在 iOS WebKit 中提取最终视频 URL。
    5. 在 test_subject_episode_source 中使用 analyze=true 和 engine=mpv 或 avplayer，按源配置静音试播。可用 channel 精确选线，设置 probeVideo=false 可直接试播。probe_video 可单独测试最终 URL。httpOK 表示 HTTP 探测结果，playback.readyMs 和 firstProgressMs 分别记录就绪和首次连续进度。
    6. 检查顶层 failureStage 的 episode、search、match 区分剧集查询、源检索和线路匹配。channels 中的 failureStage 可为 resolve、probe、hls、playback。hls.manifestHTTP 表示可选过滤请求的响应，playback.issue 表示播放内核的结果。遇到 HTTP 429 时按 retryAfterSeconds 等待。
    """
}
