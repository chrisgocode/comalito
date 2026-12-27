import Foundation
import WebKit

/// Opens a page the way a browser does, because many sites refuse anything else, and reads the recipe on it.
/// It runs on this phone: our server never sees which pages people save.
@MainActor final class PageLoader: NSObject, WKNavigationDelegate {
    enum Failure: Error {
        /// Worth trying again later.
        case offline
        case unreadable
    }

    private let web: WKWebView
    private var loaded: CheckedContinuation<Void, any Error>?

    private init(for url: URL) {
        let configuration = WKWebViewConfiguration()
        // Leaves no cookies or history behind.
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        // Instagram's page for phones leaves the video out.
        let isInstagram = RecipeSource.site(of: url) == "instagram.com"
        configuration.defaultWebpagePreferences.preferredContentMode = isInstagram ? .desktop : .mobile
        #if os(iOS)
            configuration.allowsInlineMediaPlayback = true
        #endif
        let listener = WKUserScript(source: Self.listener, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        configuration.userContentController.addUserScript(listener)
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        super.init()
        web.navigationDelegate = self
    }

    /// YouTube gives a video's subtitles to its own player only. This keeps what the player gets, for `ReadPage.js`.
    private static let listener = """
        if (/(^|\\.)youtube\\.com$/.test(location.hostname)) {
          window.comalSubtitles = "";
          const open = XMLHttpRequest.prototype.open;
          XMLHttpRequest.prototype.open = function (method, address) {
            if (String(address).includes("/api/timedtext")) {
              this.addEventListener("load", () => {
                if (typeof this.response === "string") window.comalSubtitles = this.response || window.comalSubtitles;
              });
            }
            return open.apply(this, arguments);
          };
        }
        """

    static func read(_ url: URL) async throws -> RecipePage {
        let loader = PageLoader(for: url)
        defer { loader.web.stopLoading() }
        try await loader.open(url)
        // Some pages write their text a moment after they load. A page that is only a check for robots moves on.
        var best = RecipePage()
        for _ in 0..<12 {
            try Task.checkCancellation()
            if let page = await loader.page() {
                if page.recipe(from: url) != nil { return page }
                if page.words.count >= best.words.count { best = page }
            }
            try await Task.sleep(for: .milliseconds(best.caption.isEmpty ? 500 : 250))
            if !best.caption.isEmpty { break }
        }
        guard !best.url.isEmpty else { throw Failure.unreadable }
        // TikTok gives a video only to whoever opened its page.
        let cookies = await loader.web.configuration.websiteDataStore.httpCookieStore.allCookies()
        best.cookies = cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
        return best
    }

    /// The links in someone's profile, or on a page that only lists links.
    static func bio(on url: URL) async throws -> [RecipePage.PageLink] {
        let loader = PageLoader(for: url)
        defer { loader.web.stopLoading() }
        try await loader.open(url)
        for _ in 0..<8 {
            try Task.checkCancellation()
            let script = "\(RecipePage.script)\nreturn JSON.stringify(readBio())"
            let json = try? await loader.web.callAsyncJavaScript(script, contentWorld: .page) as? String
            let links = json.flatMap { JSON.decode([RecipePage.PageLink].self, from: Data($0.utf8)) } ?? []
            if !links.isEmpty { return links }
            try await Task.sleep(for: .milliseconds(400))
        }
        return []
    }

    /// Where a page leads to on its own site.
    static func links(on url: URL) async throws -> [RecipePage.PageLink] {
        let loader = PageLoader(for: url)
        defer { loader.web.stopLoading() }
        try await loader.open(url)
        let script = "\(RecipePage.script)\nreturn JSON.stringify(readLinks())"
        let json = try? await loader.web.callAsyncJavaScript(script, contentWorld: .page) as? String
        return json.flatMap { JSON.decode([RecipePage.PageLink].self, from: Data($0.utf8)) } ?? []
    }

    /// YouTube's page for a Short leaves out its comments. The same video also has an ordinary page.
    static func fullPage(of url: URL) -> URL {
        let parts = url.pathComponents
        guard RecipeSource.site(of: url) == "youtube.com", parts.count > 2, parts[1] == "shorts" else { return url }
        return URL(string: "https://www.youtube.com/watch?v=\(parts[2])") ?? url
    }

    /// Returns once the page's words are there. Its pictures and advertising can take half a minute more.
    private func open(_ url: URL) async throws {
        let deadline = Task {
            try await Task.sleep(for: .seconds(25))
            finish(with: nil)
        }
        defer { deadline.cancel() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                loaded = continuation
                web.load(URLRequest(url: Self.fullPage(of: url), timeoutInterval: 25))
            }
        } onCancel: {
            Task { @MainActor in finish(with: CancellationError()) }
        }
        for _ in 0..<100 {
            try Task.checkCancellation()
            let state = try? await web.evaluateJavaScript("document.readyState") as? String
            if state == "interactive" || state == "complete" { return }
            try await Task.sleep(for: .milliseconds(150))
        }
    }

    private func page() async -> RecipePage? {
        let script = "\(RecipePage.script)\nreturn JSON.stringify(await readPage())"
        let json = try? await web.callAsyncJavaScript(script, contentWorld: .page) as? String
        return json.flatMap { JSON.decode(RecipePage.self, from: Data($0.utf8)) }
    }

    private func finish(with error: (any Error)?) {
        guard let loaded else { return }
        self.loaded = nil
        if let error { loaded.resume(throwing: error) } else { loaded.resume() }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation?) { finish(with: nil) }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: any Error) {
        fail(error)
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation?,
        withError error: any Error
    ) { fail(error) }

    private func fail(_ error: any Error) {
        let code = (error as? URLError)?.code
        // One page leading to the next.
        if code == .cancelled { return }
        let offline: [URLError.Code] = [
            .notConnectedToInternet, .networkConnectionLost, .timedOut, .dataNotAllowed, .internationalRoamingOff,
            .cannotConnectToHost, .dnsLookupFailed,
        ]
        finish(with: code.map(offline.contains) == true ? Failure.offline : Failure.unreadable)
    }

    /// Only web pages, never another app.
    func webView(
        _ webView: WKWebView,
        decidePolicyFor action: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        ["http", "https", "about"].contains(action.request.url?.scheme?.lowercased()) ? .allow : .cancel
    }
}
