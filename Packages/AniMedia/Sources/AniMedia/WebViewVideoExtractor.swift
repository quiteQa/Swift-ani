import AniCore
import Foundation

/// Monotonic timings only. No page URLs, request headers or cookies are retained.
public final class StreamTimings: @unchecked Sendable {
    private let lock = NSLock()
    private let start = DispatchTime.now().uptimeNanoseconds
    private var values: [String: Int] = [:]

    public init() {}

    public var elapsed: Int { Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000) }
    public var snapshot: [String: Int] { lock.withLock { values } }

    public func mark(_ key: String, value: Int? = nil) {
        let ms = value ?? elapsed
        lock.withLock { values[key] = ms }
    }

    public var summary: String {
        snapshot.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
    }
}

/// Resolved playable stream returned by `WebViewVideoExtractor`.
public struct ExtractedWebVideo: Equatable, Sendable {
    public let streamURL: URL
    public let headers: [String: String]

    public init(streamURL: URL, headers: [String: String] = [:]) {
        self.streamURL = streamURL
        self.headers = headers
    }
}

public enum WebVideoExtractionError: Error, LocalizedError, Equatable, Sendable {
    case timedOut
    case cancelled
    case invalidURL(String)
    case unsupportedPlatform
    case regionRestricted
    case captchaRequired(URL)

    public var errorDescription: String? {
        switch self {
        case .timedOut: "视频地址解析超时"
        case .cancelled: "已取消解析"
        case .invalidURL: AniL10n.string(forKey: "player_invalid_address")
        case .regionRestricted: AniL10n.string(forKey: "player_region_restricted")
        case .unsupportedPlatform: "当前平台不支持网页解析"
        case .captchaRequired: "站点需要人机验证"
        }
    }
}

/// Evaluates whether an intercepted URL matches a playable video stream,
/// supporting named capture group `(?<v>...)` extraction for nested player URLs.
public struct WebVideoURLMatcher: Sendable {
    public let pattern: String
    private let regex: NSRegularExpression?

    public init(pattern: String = #"(?i)\.(m3u8|mp4|flv)(\?.*)?$"#) {
        self.pattern = pattern
        self.regex = try? NSRegularExpression(pattern: pattern)
    }

    public static func accepts(prefix: [UInt8], playlist: Bool) -> Bool {
        guard prefix.count >= 4 else { return false }
        let text = String(decoding: prefix, as: UTF8.self)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}")))
        if playlist { return text.hasPrefix("#EXTM3U") }
        let lower = text.lowercased()
        if lower.hasPrefix("<") || lower.hasPrefix("{") || lower.hasPrefix("[") { return false }
        if lower.hasPrefix("#extm3u") || text.hasPrefix("FLV") || text.hasPrefix("OggS") { return true }
        return String(bytes: prefix, encoding: .utf8) == nil || prefix.contains { $0 < 9 || (14...31).contains($0) }
    }

    public func matches(_ urlString: String) -> Bool {
        extractURL(from: urlString) != nil
    }

    public func extractURL(from urlString: String) -> String? {
        // A player URL can end in a nested media URL. Default patterns only describe the path.
        if pattern == #"(?i)\.(m3u8|mp4)(\?.*)?$"# || pattern == #"(?i)\.(m3u8|mp4|flv)(\?.*)?$"# {
            guard let url = URL(string: urlString) else { return nil }
            let ext = url.pathExtension.lowercased()
            return ext == "m3u8" || ext == "mp4" || (ext == "flv" && pattern.contains("flv")) ? urlString : nil
        }
        if let regex {
            let fullRange = NSRange(urlString.startIndex..<urlString.endIndex, in: urlString)
            guard let match = regex.firstMatch(in: urlString, options: [], range: fullRange) else {
                return nil
            }
            let namedRange = match.range(withName: "v")
            if namedRange.location != NSNotFound, let swiftRange = Range(namedRange, in: urlString) {
                let rawGroup = String(urlString[swiftRange])
                if !rawGroup.isEmpty {
                    if rawGroup.hasPrefix("https://") || rawGroup.hasPrefix("http://") { return rawGroup }
                    let decoded = rawGroup.removingPercentEncoding ?? rawGroup
                    if decoded.hasPrefix("http://") || decoded.hasPrefix("https://") {
                        return decoded
                    }
                    return rawGroup
                }
            }
            return urlString
        }
        return urlString.range(of: pattern, options: .regularExpression) != nil ? urlString : nil
    }
}

#if canImport(WebKit) && canImport(UIKit)
import SwiftUI
import UIKit
import WebKit

/// Offscreen `WKWebView` video URL sniffer injecting all-frame JS hooks (`fetch`, `XHR`, `HTMLMediaElement`)
/// matching `IosWebViewVideoExtractor`.
@MainActor
public final class WebViewVideoExtractor: NSObject {
    private static let handlerName = "AniIntercept"
    private static let hookScript = #"""
    (function() {
        if (window.__aniHookInstalled) return;
        window.__aniHookInstalled = true;
        const seen = new Map();
        function report(value, evidence = 3) {
            try {
                if (!value || seen.size >= 768) return;
                const address = new URL(value, document.baseURI);
                if (!/^https?:$/.test(address.protocol) || address.href.length > 8192 ||
                    address.username || address.password || (seen.get(address.href) || 0) >= evidence) return;
                seen.set(address.href, evidence);
                window.webkit.messageHandlers.AniIntercept.postMessage({url:address.href, evidence});
            } catch (_) {}
        }
        const fetchImpl = window.fetch;
        if (fetchImpl) window.fetch = function(input) {
            report(input && input.url || input);
            return fetchImpl.apply(this, arguments);
        };
        const openImpl = XMLHttpRequest.prototype.open;
        XMLHttpRequest.prototype.open = function(method, url) {
            report(url);
            return openImpl.apply(this, arguments);
        };
        // Detached media elements can start loading before insertion into the document.
        for (const ctor of [window.HTMLMediaElement, window.HTMLSourceElement]) {
            try {
                const proto = ctor.prototype;
                const desc = Object.getOwnPropertyDescriptor(proto, 'src');
                if (!desc || !desc.configurable || !desc.set) continue;
                Object.defineProperty(proto, 'src', {
                    ...desc, set(value) {
                        desc.set.call(this, value);
                        if (this.tagName === 'VIDEO' || this.tagName === 'SOURCE') report(this.src, 4);
                    }
                });
            } catch (_) {}
        }
        function inspect(el) {
            if (!el || !el.matches) return;
            if (el.matches('video,video source,source[type^="video"]')) {
                if (el.tagName === 'VIDEO') el.muted = true;
                report(el.currentSrc, el.readyState >= 1 ? 5 : 4);
                report(el.getAttribute('src'), 4);
                report(el.getAttribute('data-src'), 4);
            } else if (el.matches('iframe')) report(el.getAttribute('src'), 1);
        }
        function scan(root) {
            inspect(root);
            if (root.querySelectorAll) root.querySelectorAll('video,source,iframe').forEach(inspect);
        }
        for (const event of ['loadstart','loadedmetadata','canplay','playing']) {
            document.addEventListener(event, e => inspect(e.target), true);
        }
        new MutationObserver(records => {
            for (const rec of records) {
                if (rec.type === 'attributes') inspect(rec.target);
                else rec.addedNodes.forEach(scan);
            }
        }).observe(document, {subtree:true, childList:true, attributes:true, attributeFilter:['src','data-src']});
        try {
            const observe = entries => entries.forEach(e => {
                if (!['img','css','font','script'].includes(e.initiatorType)) report(e.name, 2);
            });
            const observer = new PerformanceObserver(list => observe(list.getEntries()));
            observer.observe({entryTypes:['resource']});
            observe(performance.getEntriesByType('resource'));
        } catch (_) {}
        scan(document);
        document.addEventListener('DOMContentLoaded', () => {
            scan(document);
            if (window === window.top) window.webkit.messageHandlers.AniIntercept.postMessage({ready:true});
        }, {once:true});
    })();
    """#

    private var trace = StreamTimings()
    private var checkingVerification = false
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<ExtractedWebVideo, Error>?
    private var timeoutTask: Task<Void, Never>?
    private var selection = WebVideoSelection()
    private var selectionTask: Task<Void, Never>?
    private var restrictedNotice = false
    private var matcher = WebVideoURLMatcher()
    private var refererURL: URL?
    private var customHeaders: [String: String] = [:]
    private var hasAttemptedAutoImageCaptcha = false

    public override init() {
        super.init()
    }

    public func extract(
        pageURL: URL,
        headers: [String: String] = [:],
        matcher: WebVideoURLMatcher = WebVideoURLMatcher(),
        timeout: Duration = .seconds(20),
        timings: StreamTimings = StreamTimings()
    ) async throws -> ExtractedWebVideo {
        defer { withExtendedLifetime(self) {} }
        try Task.checkCancellation()
        try await MediaRequestLimits.shared.check(pageURL.absoluteString)
        try Task.checkCancellation()
        guard continuation == nil else { throw WebVideoExtractionError.cancelled }
        trace = timings
        self.matcher = matcher
        self.refererURL = pageURL
        self.customHeaders = headers

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                self.continuation = cont
                let controller = WKUserContentController()
                let script = WKUserScript(
                    source: Self.hookScript,
                    injectionTime: .atDocumentStart,
                    forMainFrameOnly: false
                )
                controller.addUserScript(script)
                controller.add(WeakScriptMessageHandler(delegate: self), name: Self.handlerName)

                let config = WKWebViewConfiguration()
                config.websiteDataStore = .default()
                config.userContentController = controller
                config.allowsInlineMediaPlayback = true
                config.mediaTypesRequiringUserActionForPlayback = []

                let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 1000), configuration: config)
                view.navigationDelegate = self
                view.isUserInteractionEnabled = false
                view.accessibilityElementsHidden = true
                view.isOpaque = false
                view.alpha = 0.01
                if let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                    .first(where: { $0.activationState == .foregroundActive })?.keyWindow {
                    window.insertSubview(view, at: 0)
                }
                view.customUserAgent = headers.first { $0.key.lowercased() == "user-agent" }?.value
                self.webView = view

                var request = URLRequest(url: pageURL)
                for (key, value) in headers {
                    request.setValue(value, forHTTPHeaderField: key)
                }
                trace.mark("loadStartMs")
                view.load(request)

                self.timeoutTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: timeout)
                    guard let self, !Task.isCancelled else { return }
                    self.trace.mark("timeoutMs")
                    if let best = self.selection.best {
                        self.finish(with: .success(best))
                    } else {
                        let error: WebVideoExtractionError = self.restrictedNotice ? .regionRestricted : .timedOut
                        self.finish(with: .failure(error))
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.trace === timings else { return }
                self.finish(with: .failure(WebVideoExtractionError.cancelled))
            }
        }
    }

    private func handleCandidateURL(_ raw: String, frame: URL?, evidence: WebVideoSelection.Evidence) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard continuation != nil, trimmed.utf8.count <= 8192 else { return }
        let resolved = URL(string: trimmed, relativeTo: frame ?? webView?.url ?? refererURL)?.absoluteURL
        guard let candidate = resolved,
              let extractedString = matcher.extractURL(from: candidate.absoluteString),
              let url = URL(string: extractedString, relativeTo: candidate)?.absoluteURL,
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host != nil, url.user == nil, url.password == nil else {
            return
        }

        guard let refererURL, selection.consider(url, evidence: evidence, frame: frame ?? webView?.url,
                                                page: refererURL, headers: customHeaders) else { return }
        trace.mark("candidateMs")
        trace.mark("evidence", value: evidence.rawValue)
        if selection.score >= 10, let best = selection.best {
            finish(with: .success(best))
            return
        }
        // A navigation or preload can precede the actual video element. Keep a fixed, bounded window.
        scheduleSelection(after: selection.score >= 6 ? 140 : 320)
    }

    private func scheduleSelection(after milliseconds: Int) {
        guard selectionTask == nil else { return }
        selectionTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(milliseconds)) } catch { return }
            guard let self, !Task.isCancelled, self.continuation != nil else { return }
            if let best = self.selection.best {
                self.finish(with: .success(best))
            } else if self.restrictedNotice {
                self.finish(with: .failure(WebVideoExtractionError.regionRestricted))
            }
        }
    }

    private func finish(with result: Result<ExtractedWebVideo, Error>) {
        guard let cont = continuation else { return }
        continuation = nil
        cleanup()
        cont.resume(with: result)
    }

    private func cleanup() {
        selectionTask?.cancel()
        selectionTask = nil
        selection = WebVideoSelection()
        restrictedNotice = false
        customHeaders.removeAll()
        refererURL = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        hasAttemptedAutoImageCaptcha = false
        checkingVerification = false
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        webView?.removeFromSuperview()
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: Self.handlerName)
        webView = nil
    }
}

extension WebViewVideoExtractor: WKScriptMessageHandler, WKNavigationDelegate {
    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let webView, message.webView === webView else { return }
        if message.frameInfo.isMainFrame, let event = message.body as? [String: Bool], event["ready"] == true {
            trace.mark("domReadyMs")
            inspectVerification(webView)
        }
        if let event = message.body as? [String: Any], let raw = event["url"] as? String,
           let level = event["evidence"] as? Int, let evidence = WebVideoSelection.Evidence(rawValue: level) {
            handleCandidateURL(raw, frame: message.frameInfo.request.url, evidence: evidence)
        }
    }

    public func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard self.webView === webView else { decisionHandler(.cancel); return }
        if let urlString = navigationAction.request.url?.absoluteString {
            handleCandidateURL(urlString, frame: navigationAction.sourceFrame.request.url, evidence: .navigation)
        }
        decisionHandler(.allow)
    }

    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard self.webView === webView else { return }
        trace.mark("commitMs")
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                        withError error: Error) {
        navigationFailed(webView, error)
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        navigationFailed(webView, error)
    }

    private func navigationFailed(_ view: WKWebView, _ error: Error) {
        guard webView === view, continuation != nil else { return }
        let ns = error as NSError
        // A redirect or client-side navigation can supersede an in-flight page.
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        if ns.domain == "WebKitErrorDomain" && ns.code == 102 { return }
        if selection.best != nil || restrictedNotice { return }
        trace.mark("navigationFailedMs")
        trace.mark("navigationCode", value: ns.code)
        finish(with: .failure(error))
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard self.webView === webView else { return }
        trace.mark("processTerminatedMs")
        finish(with: .failure(URLError(.networkConnectionLost)))
    }

    public func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                        decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        guard self.webView === webView, navigationResponse.isForMainFrame,
              let http = navigationResponse.response as? HTTPURLResponse else {
            decisionHandler(.allow)
            return
        }
        trace.mark("responseMs")
        trace.mark("pageHTTP", value: http.statusCode)
        // 403 and 503 may contain an interactive verification page.
        if http.statusCode == 429 {
            let limit = MediaRateLimit(retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
            let page = refererURL?.absoluteString
            let destination = http.url?.absoluteString
            decisionHandler(.cancel)
            Task {
                if let page { await MediaRequestLimits.shared.record(limit, for: page) }
                if let destination, destination != page { await MediaRequestLimits.shared.record(limit, for: destination) }
            }
            finish(with: .failure(limit))
            return
        }
        if [404, 410].contains(http.statusCode) {
            decisionHandler(.cancel)
            finish(with: .failure(URLError(.badServerResponse)))
            return
        }
        decisionHandler(.allow)
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard self.webView === webView, continuation != nil else { return }
        trace.mark("pageLoadedMs")
        inspectVerification(webView)
    }

    private func inspectVerification(_ webView: WKWebView) {
        guard self.webView === webView, continuation != nil, !checkingVerification else { return }
        checkingVerification = true
        let began = trace.elapsed
        let extractHTMLScript = """
        (function() {
            var html = (document.documentElement && document.documentElement.outerHTML) || '';
            const notice = document.querySelector('[role="alert"], .player-error, .video-error, .error-message');
            const text = (notice || document.body)?.innerText || '';
            return {html:html.slice(0, 14000), text:text.length <= 512 ? text : ''};
        })();
        """
        webView.evaluateJavaScript(extractHTMLScript) { [weak self] result, _ in
            guard let self, self.webView === webView, self.continuation != nil else { return }
            self.checkingVerification = false
            defer { self.trace.mark("verificationCheckMs", value: self.trace.elapsed - began) }
            guard let result = result as? [String: String], let html = result["html"], !html.isEmpty else { return }
            if let text = result["text"], WebVideoSelection.restrictedNotice(text) {
                self.trace.mark("regionNoticeMs")
                self.restrictedNotice = true
                self.scheduleSelection(after: 450)
                return
            }
            guard self.selection.best == nil else { return }
            let targetURL = webView.url ?? self.refererURL
            guard let targetURL else { return }
            guard let captchaKind = WebCaptchaDetector.detect(pageURL: targetURL.absoluteString, html: html) else {
                return
            }
            self.trace.mark("verificationDetectedMs")
            self.checkingVerification = true
            Task { @MainActor [weak self] in
                guard let self, self.webView === webView, self.continuation != nil else { return }
                if captchaKind == .image && !self.hasAttemptedAutoImageCaptcha {
                    self.hasAttemptedAutoImageCaptcha = true
                    let solvedHTML = await MacCMSImageCaptchaSolver().attemptSolve(
                        pageURL: targetURL,
                        headers: self.customHeaders
                    )
                    guard self.webView === webView, self.continuation != nil else { return }
                    if solvedHTML != nil, let activeWebView = self.webView {
                        let cookies = HTTPCookieStorage.shared.cookies(for: targetURL) ?? []
                        for cookie in cookies {
                            await activeWebView.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
                        }
                        var reloadRequest = URLRequest(url: targetURL)
                        for (k, v) in self.customHeaders {
                            reloadRequest.setValue(v, forHTTPHeaderField: k)
                        }
                        guard self.webView === activeWebView else { return }
                        self.checkingVerification = false
                        activeWebView.load(reloadRequest)
                        return
                    }
                }
                self.finish(with: .failure(WebVideoExtractionError.captchaRequired(targetURL)))
            }
        }
    }
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?
    init(delegate: WKScriptMessageHandler) { self.delegate = delegate }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

/// Interactive `WKWebView` captcha solving sheet harvesting verified cookies back into `HTTPCookieStorage`.
public struct WebCaptchaSheetView: View {
    public let url: URL
    private let userAgent: String?
    public let onCompleted: ([HTTPCookie]) -> Void
    public let onCancel: () -> Void

    public init(
        url: URL,
        userAgent: String? = nil,
        onCompleted: @escaping ([HTTPCookie]) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.url = url
        self.userAgent = userAgent
        self.onCompleted = onCompleted
        self.onCancel = onCancel
    }

    public var body: some View {
        NavigationStack {
            CaptchaWebViewRepresentable(url: url, userAgent: userAgent)
                .navigationTitle("人机验证")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消", action: onCancel)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") {
                            WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                                let host = url.host?.lowercased() ?? ""
                                let scoped = cookies.filter { cookie in
                                    let domain = cookie.domain.lowercased()
                                    return domain == host || (domain.hasPrefix(".") &&
                                        (host == String(domain.dropFirst()) || host.hasSuffix(domain)))
                                }
                                HTTPCookieStorage.shared.setCookies(scoped, for: url, mainDocumentURL: url)
                                onCompleted(scoped)
                            }
                        }
                    }
                }
        }
    }
}

private struct CaptchaWebViewRepresentable: UIViewRepresentable {
    let url: URL

    let userAgent: String?

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.customUserAgent = userAgent
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
#endif
