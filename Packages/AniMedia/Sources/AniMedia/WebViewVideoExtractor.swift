import Foundation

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
    case captchaRequired(URL)

    public var errorDescription: String? {
        switch self {
        case .timedOut: "视频地址解析超时"
        case .cancelled: "已取消解析"
        case .invalidURL(let raw): "无效地址：\(raw)"
        case .unsupportedPlatform: "当前平台不支持网页解析"
        case .captchaRequired: "站点需要人机验证"
        }
    }
}

/// Evaluates whether an intercepted URL matches a playable video stream.
public struct WebVideoURLMatcher: Sendable {
    public let pattern: String

    public init(pattern: String = #"(?i)\.(m3u8|mp4|flv)(\?.*)?$"#) {
        self.pattern = pattern
    }

    public func matches(_ urlString: String) -> Bool {
        urlString.range(of: pattern, options: .regularExpression) != nil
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
    private static let hookScript = """
    (function() {
        if (window.__aniHookInstalled) return;
        window.__aniHookInstalled = true;
        function report(url) {
            if (!url || typeof url !== 'string') return;
            try { window.webkit.messageHandlers.AniIntercept.postMessage(url); } catch (_) {}
        }
        const origFetch = window.fetch;
        if (origFetch) {
            window.fetch = function(input) {
                try {
                    const url = typeof input === 'string' ? input : (input && input.url);
                    report(url);
                } catch (_) {}
                return origFetch.apply(this, arguments);
            };
        }
        const origOpen = XMLHttpRequest.prototype.open;
        XMLHttpRequest.prototype.open = function(method, url) {
            try { report(String(url)); } catch (_) {}
            return origOpen.apply(this, arguments);
        };
        const origSetAttr = HTMLMediaElement.prototype.setAttribute;
        HTMLMediaElement.prototype.setAttribute = function(name, value) {
            if (String(name).toLowerCase() === 'src') { report(String(value)); }
            return origSetAttr.apply(this, arguments);
        };
    })();
    """

    private var webView: WKWebView?
    private var continuation: CheckedContinuation<ExtractedWebVideo, Error>?
    private var timeoutTask: Task<Void, Never>?
    private var matcher = WebVideoURLMatcher()
    private var refererURL: URL?
    private var customHeaders: [String: String] = [:]

    public override init() {
        super.init()
    }

    public func extract(
        pageURL: URL,
        headers: [String: String] = [:],
        matcher: WebVideoURLMatcher = WebVideoURLMatcher(),
        timeout: Duration = .seconds(20)
    ) async throws -> ExtractedWebVideo {
        cleanup()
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
                config.userContentController = controller
                config.allowsInlineMediaPlayback = true
                config.mediaTypesRequiringUserActionForPlayback = []

                let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 1000), configuration: config)
                view.navigationDelegate = self
                if let ua = headers["User-Agent"] {
                    view.customUserAgent = ua
                } else {
                    view.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
                }
                self.webView = view

                var request = URLRequest(url: pageURL)
                for (key, value) in headers {
                    request.setValue(value, forHTTPHeaderField: key)
                }
                view.load(request)

                self.timeoutTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: timeout)
                    guard let self, !Task.isCancelled else { return }
                    self.finish(with: .failure(WebVideoExtractionError.timedOut))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.finish(with: .failure(WebVideoExtractionError.cancelled))
            }
        }
    }

    private func handleCandidateURL(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let resolved = URL(string: trimmed, relativeTo: refererURL)?.absoluteURL
        guard let url = resolved, matcher.matches(url.absoluteString) else { return }

        var headers = customHeaders
        if let refererURL, headers["Referer"] == nil {
            headers["Referer"] = refererURL.absoluteString
        }
        finish(with: .success(ExtractedWebVideo(streamURL: url, headers: headers)))
    }

    private func finish(with result: Result<ExtractedWebVideo, Error>) {
        guard let cont = continuation else { return }
        continuation = nil
        cleanup()
        cont.resume(with: result)
    }

    private func cleanup() {
        timeoutTask?.cancel()
        timeoutTask = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: Self.handlerName)
        webView = nil
    }
}

extension WebViewVideoExtractor: WKScriptMessageHandler, WKNavigationDelegate {
    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if let raw = message.body as? String {
            handleCandidateURL(raw)
        }
    }

    public func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        if let urlString = navigationAction.request.url?.absoluteString {
            handleCandidateURL(urlString)
        }
        decisionHandler(.allow)
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard continuation != nil else { return }
        let detectScript = """
        (function() {
            var title = (document.title || '').toLowerCase();
            var html = (document.documentElement && document.documentElement.innerHTML || '').slice(0, 6000).toLowerCase();
            if (title.includes('just a moment') || title.includes('attention required') || title.includes('captcha') || title.includes('验证')) return true;
            if (html.includes('cf-browser-verification') || html.includes('challenges.cloudflare.com') || html.includes('cf-turnstile') || html.includes('g-recaptcha') || html.includes('h-captcha')) return true;
            return false;
        })();
        """
        webView.evaluateJavaScript(detectScript) { [weak self] result, _ in
            guard let self, let isCaptcha = result as? Bool, isCaptcha else { return }
            let targetURL = webView.url ?? self.refererURL
            if let targetURL {
                Task { @MainActor [weak self] in
                    self?.finish(with: .failure(WebVideoExtractionError.captchaRequired(targetURL)))
                }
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
    public let onCompleted: ([HTTPCookie]) -> Void
    public let onCancel: () -> Void

    public init(
        url: URL,
        onCompleted: @escaping ([HTTPCookie]) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.url = url
        self.onCompleted = onCompleted
        self.onCancel = onCancel
    }

    public var body: some View {
        NavigationStack {
            CaptchaWebViewRepresentable(url: url)
                .navigationTitle("人机验证")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消", action: onCancel)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") {
                            WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                                for cookie in cookies {
                                    HTTPCookieStorage.shared.setCookie(cookie)
                                }
                                onCompleted(cookies)
                            }
                        }
                    }
                }
        }
    }
}

private struct CaptchaWebViewRepresentable: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero)
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
#endif
