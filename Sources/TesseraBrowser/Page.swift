import AppKit
import Combine
import CoreGraphics
import SwiftUI
import TesseraCore
import WebKit

/// What a page needs from the window it's in.
@MainActor
protocol PageOwner: AnyObject {
    var window: NSWindow? { get }
    func pageChanged(_ p: Page)
    /// Another tab, with WebKit's own settings if the page asked for it.
    func openTab(_ url: URL?, like c: WKWebViewConfiguration?, inBackground: Bool) -> Page?
    func closePage(_ p: Page)
}

/// One tab. Everything a site may want beyond showing itself goes through here, and is asked or refused.
@MainActor
final class Page: NSObject, ObservableObject, Identifiable {
    struct Problem: Equatable { var symbol: String, title: String, text: String, canRetry = true, isCare = false }

    nonisolated let id = UUID()
    /// Where cookies go. A private window has one of its own, only in memory.
    private let store: WKWebsiteDataStore
    weak var owner: PageOwner?
    private let settings: BrowserSettings
    @Published private(set) var web: WKWebView?
    @Published private(set) var title = ""
    @Published private(set) var url: URL?
    @Published private(set) var isLoading = false
    @Published private(set) var progress = 0.0
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    /// Everything on it came through a secure connection.
    @Published private(set) var isSecure = false
    /// The page's own background, for the glass behind it.
    @Published private(set) var color: Int?
    @Published var problem: Problem?
    private var dialogs = 0, isSilenced = false, crashes = 0
    private var answers: [String: Bool] = [:]
    /// Where you went on after the warning. Only this tab, only until it's closed.
    private var allowed: Set<String> = []

    /// Our own script runs in a world of its own, where the page can't see or change it.
    private static let world = WKContentWorld.world(name: "Tessera")

    init(_ settings: BrowserSettings, _ store: WKWebsiteDataStore) { self.settings = settings; self.store = store; super.init() }

    var name: String { !title.isEmpty ? title : url == nil ? L("New tab") : Browsing.shown(url) }

    // MARK: Setting up

    private static func configuration(_ store: WKWebsiteDataStore) -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = store
        // Sites look at this to decide which version to send. It's Safari's engine, so Safari's version is the right one.
        c.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        c.preferences.isFraudulentWebsiteWarningEnabled = true
        c.preferences.javaScriptCanOpenWindowsAutomatically = false
        c.preferences.isElementFullscreenEnabled = true
        c.upgradeKnownHostsToHTTPS = true
        c.userContentController.addUserScript(WKUserScript(source: PageScript.source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world))
        // The only thing that ever comes from a page to the app: one color.
        c.userContentController.add(ColorListener.shared, contentWorld: world, name: "tesseraColor")
        return c
    }

    @discardableResult
    func makeWeb(_ given: WKWebViewConfiguration? = nil) -> WKWebView {
        if let web { return web }
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 600), configuration: given ?? Self.configuration(store))
        w.navigationDelegate = self
        w.uiDelegate = self
        w.allowsBackForwardNavigationGestures = true
        w.allowsMagnification = true
        w.underPageBackgroundColor = .clear
        // Lets the window behind shine through where a page has no background. Asked first, in case Apple takes it away.
        if w.responds(to: NSSelectorFromString("_setDrawsBackground:")) { w.setValue(false, forKey: "drawsBackground") }
        // Sites that have a light and a dark side get the one that suits Tessera.
        w.appearance = NSAppearance(named: BrowserSettings.isLight(settings.back) ? .aqua : .darkAqua)
        web = w
        if given == nil { Blocker.shared.apply(to: w, settings.state.blocks) }
        return w
    }

    // MARK: Going places

    func go(_ u: URL) {
        guard Browsing.way(u, isMain: true, isPressed: true) == .go else { return }
        problem = nil
        url = u
        makeWeb().load(URLRequest(url: u))
        refresh()
    }
    /// Waits with loading until somebody looks. Otherwise every tab from last time would start at once.
    func sleep(at u: URL) { if web == nil { url = u } }
    func wake() { if web == nil, problem == nil, let url { go(url) } }
    func reload() {
        problem = nil
        guard let web else { return }
        if web.url == nil, let url { web.load(URLRequest(url: url)) } else { web.reload() }
    }
    /// Email and banks: a question first.
    private func warn(_ care: Browsing.Care, _ u: URL) {
        url = u
        problem = care == .mail
            ? Problem(symbol: "envelope.badge.shield.half.filled", title: "Not for your email", text: "This browser is for videos and music. Your email can reset all your other passwords, so open it in your main browser.", isCare: true)
            : Problem(symbol: "building.columns", title: "Not for banks", text: "This browser is for videos and music. For anything with money, use your main browser or the bank's own app.", isCare: true)
        owner?.pageChanged(self)
    }
    /// Back to what was there before the warning.
    func leaveWarning() {
        problem = nil
        if web?.url == nil { close(); url = nil; title = "" }
        refresh()
        owner?.pageChanged(self)
    }
    func goAnyway() {
        guard let u = url, let h = u.host?.lowercased() else { return }
        allowed.insert(h)
        go(u)
        owner?.pageChanged(self)
    }
    func openElsewhere() {
        guard let u = url else { return }
        let all = NSWorkspace.shared
        var app = all.urlForApplication(toOpen: u)
        // It may be your main browser itself.
        if app.flatMap({ Bundle(url: $0)?.bundleIdentifier }) == Bundle.main.bundleIdentifier { app = all.urlForApplication(withBundleIdentifier: "com.apple.Safari") }
        guard let app else { return }
        all.open([u], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        leaveWarning()
    }
    func stop() { web?.stopLoading() }
    func back() { if problem?.isCare == true { leaveWarning() } else { problem = nil; web?.goBack() } }
    func forward() { problem = nil; web?.goForward() }
    func zoom(_ by: CGFloat?) { if let web { web.pageZoom = by.map { min(max(web.pageZoom * $0, 0.4), 4) } ?? 1 } }
    func find(_ text: String, backwards: Bool = false, _ done: @escaping @MainActor (Bool) -> Void) {
        guard let web, !text.isEmpty else { done(true); return }
        let c = WKFindConfiguration()
        c.backwards = backwards
        c.wraps = true
        web.find(text, configuration: c) { r in
            let found = r.matchFound
            MainActor.assumeIsolated { done(found) }
        }
    }

    /// Reads what WebKit knows. Called often, so it only tells the rest when something changed.
    func refresh() {
        guard let w = web else { return }
        var changed = false
        func set<T: Equatable>(_ path: ReferenceWritableKeyPath<Page, T>, _ v: T) { if self[keyPath: path] != v { self[keyPath: path] = v; changed = true } }
        set(\.title, w.title ?? "")
        if problem == nil, let u = w.url { set(\.url, u) }
        set(\.isLoading, w.isLoading)
        set(\.progress, w.estimatedProgress)
        set(\.canGoBack, w.canGoBack)
        set(\.canGoForward, w.canGoForward)
        set(\.isSecure, w.url?.scheme == "https" && w.hasOnlySecureContent)
        if changed { owner?.pageChanged(self) }
    }

    func heard(_ css: String) {
        let c = Browsing.pageColor(css) ?? 0xFFFFFF
        if c != color { color = c; owner?.pageChanged(self) }
    }

    /// Takes the page's background away or gives it back.
    func applyLook() {
        let on = settings.state.clearsPages && settings.state.clearness > 0.01
        web?.evaluateJavaScript("window.tesseraClear && window.tesseraClear(\(on))", in: nil, in: Self.world)
    }
    func applyBlocking() { if let web { Blocker.shared.apply(to: web, settings.state.blocks) } }

    func close() {
        web?.stopLoading()
        web?.navigationDelegate = nil
        web?.uiDelegate = nil
        web?.removeFromSuperview()
        web = nil
    }

    // MARK: Asking

    private func host(_ o: WKSecurityOrigin) -> String { o.host.isEmpty ? L("This page") : o.host }

    private func ask(_ title: String, _ text: String, yes: String, no: String = "Cancel", isWarning: Bool = false) async -> Bool {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        if isWarning { a.alertStyle = .critical }
        // The safe answer is the one that Return gives.
        a.addButton(withTitle: L(no))
        a.addButton(withTitle: L(yes))
        guard let w = owner?.window else { return false }
        return await a.beginSheetModal(for: w) == .alertSecondButtonReturn
    }

    /// Sites that ask again and again would keep you from closing them.
    private func mayTalk(_ from: String) async -> Bool {
        dialogs += 1
        if isSilenced { return false }
        if dialogs > 3, await ask(L("%@ keeps showing messages", from), L("Should they stop?"), yes: "Stop them", no: "Keep them") { isSilenced = true; return false }
        return true
    }
}

// MARK: - Where it goes

extension Page: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let u = navigationAction.request.url else { return .cancel }
        let isMain = navigationAction.targetFrame?.isMainFrame ?? true, isPressed = navigationAction.navigationType == .linkActivated
        switch Browsing.way(u, isMain: isMain, isPressed: isPressed) {
        case .refuse: return .cancel
        case .ask:
            let from = Browsing.shown(webView.url)
            if await ask(L("Open another app?"), L("%@ wants to open a link in another app.", from.isEmpty ? L("This page") : from) + "\n\n" + String(u.absoluteString.prefix(200)), yes: "Open") { NSWorkspace.shared.open(u) }
            return .cancel
        case .go: break
        }
        if navigationAction.shouldPerformDownload { return .download }
        if isPressed, navigationAction.modifierFlags.contains(.command) || navigationAction.buttonNumber == 2 {
            _ = owner?.openTab(u, like: nil, inBackground: !navigationAction.modifierFlags.contains(.shift))
            return .cancel
        }
        if isMain, let care = Browsing.care(u), !allowed.contains(u.host?.lowercased() ?? "") { warn(care, u); return .cancel }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let kept = (navigationResponse.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") ?? false
        return kept || !navigationResponse.canShowMIMEType ? .download : .allow
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { Downloads.shared.take(download, from: webView.url, window: owner?.window) }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { Downloads.shared.take(download, from: webView.url, window: owner?.window) }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { problem = nil; refresh() }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        // Another page, so it starts with a clean record.
        dialogs = 0; isSilenced = false
        refresh()
        applyLook()
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { crashes = 0; refresh(); applyLook() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        crashes += 1
        if crashes < 3 { webView.reload() } else { problem = Problem(symbol: "exclamationmark.triangle", title: "This page stopped working", text: "It closed itself several times. The other tabs aren't affected.") }
        owner?.pageChanged(self)
    }

    private func failed(_ error: Error) {
        let e = error as NSError
        refresh()
        // Stopped by you, or it became a download.
        if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled || e.domain == "WebKitErrorDomain" { return }
        if let u = e.userInfo[NSURLErrorFailingURLErrorKey] as? URL { url = u }
        switch e.code {
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost: problem = Problem(symbol: "wifi.slash", title: "No internet", text: "Check your connection and try again.")
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: problem = Problem(symbol: "questionmark.circle", title: "This site can't be found", text: "Check the address for typing mistakes.")
        case NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid, NSURLErrorSecureConnectionFailed, NSURLErrorClientCertificateRejected:
            problem = Problem(symbol: "lock.slash", title: "This connection isn't safe", text: "The site can't prove who it is, so somebody may be pretending to be it. That's why it isn't shown.", canRetry: false)
        default: problem = Problem(symbol: "exclamationmark.circle", title: "This page can't be opened", text: e.localizedDescription)
        }
        owner?.pageChanged(self)
    }
}

// MARK: - What it asks for

extension Page: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // Only after a click; WebKit holds back the ones that come by themselves.
        owner?.openTab(nil, like: configuration, inBackground: false)?.web
    }
    func webViewDidClose(_ webView: WKWebView) { owner?.closePage(self) }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        let from = host(frame.securityOrigin)
        guard await mayTalk(from), let w = owner?.window else { return }
        let a = NSAlert()
        // Whose words these are always stands first, so nobody can pretend to be the browser or the Mac.
        a.messageText = L("%@ says", from)
        a.informativeText = String(message.prefix(1500))
        a.addButton(withTitle: L("OK"))
        _ = await a.beginSheetModal(for: w)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        let from = host(frame.securityOrigin)
        guard await mayTalk(from) else { return false }
        return await ask(L("%@ asks", from), String(message.prefix(1500)), yes: "OK")
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        let from = host(frame.securityOrigin)
        guard await mayTalk(from), let w = owner?.window else { return nil }
        let a = NSAlert(), field = NSTextField(frame: CGRect(x: 0, y: 0, width: 280, height: 24))
        a.messageText = L("%@ asks", from)
        a.informativeText = String(prompt.prefix(1500))
        field.stringValue = defaultText ?? ""
        a.accessoryView = field
        a.addButton(withTitle: L("OK"))
        a.addButton(withTitle: L("Cancel"))
        return await a.beginSheetModal(for: w) == .alertFirstButtonReturn ? field.stringValue : nil
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        guard let w = owner?.window else { return nil }
        let p = NSOpenPanel()
        p.message = L("Choose what to send to %@", host(frame.securityOrigin))
        p.allowsMultipleSelection = parameters.allowsMultipleSelection
        p.canChooseDirectories = parameters.allowsDirectories
        p.canChooseFiles = true
        return await p.beginSheetModal(for: w) == .OK ? p.urls : nil
    }

    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision {
        let what: String
        switch type {
        case .camera: what = "%@ wants to use your camera"
        case .microphone: what = "%@ wants to use your microphone"
        default: what = "%@ wants to use your camera and microphone"
        }
        // The same question from the same site is asked once per tab.
        let key = origin.host + what
        if let known = answers[key] { return known ? .grant : .deny }
        let yes = await ask(L(what, host(origin)), L("Only allow this if you just started a call or a recording there."), yes: "Allow", no: "Don't allow")
        answers[key] = yes
        return yes ? .grant : .deny
    }
}

/// Hears the one thing pages may tell: their background color.
@MainActor
final class ColorListener: NSObject, WKScriptMessageHandler {
    static let shared = ColorListener()
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let css = message.body as? String else { return }
        (message.webView?.navigationDelegate as? Page)?.heard(css)
    }
}

/// Makes a page's background see-through and tells which color it had.
enum PageScript {
    static let source = """
    (function () {
      if (window.tesseraClear) return;
      var on = false, style = null, told = null, timer = 0;
      function solid(e) {
        var s = getComputedStyle(e), c = s.backgroundColor, m = c.match(/[\\d.]+/g);
        return m && (m.length < 4 || +m[3] > 0.6) ? c : null;
      }
      function tell() {
        var b = document.body, was = style && style.disabled;
        if (style) style.disabled = true;
        // What's really behind the text in the middle, which isn't always the page's own background.
        var here = document.elementsFromPoint(innerWidth / 2, innerHeight / 2), c = '';
        for (var i = 0; i < here.length && !c; i++) {
          var r = here[i].getBoundingClientRect();
          if (r.width > innerWidth * 0.45 && r.height > innerHeight * 0.45 && !/^(IMG|VIDEO|CANVAS|IFRAME|BUTTON)$/i.test(here[i].tagName)) c = solid(here[i]) || '';
        }
        c = c || (b && solid(b)) || solid(document.documentElement) || (/dark/.test(getComputedStyle(document.documentElement).colorScheme) && matchMedia('(prefers-color-scheme: dark)').matches ? 'rgb(28, 28, 30)' : '');
        if (style) style.disabled = was;
        if (c !== told) { told = c; window.webkit.messageHandlers.tesseraColor.postMessage(c || 'none'); }
      }
      // Big plain areas right behind the text, such as the column in the middle. Pictures, videos and small things stay.
      function sweep() {
        if (!on || !document.body) return;
        var w = innerWidth, h = innerHeight, line = [document.body], seen = 0;
        while (line.length && seen < 500) {
          var kids = line.shift().children;
          for (var i = 0; i < kids.length && seen < 500; i++) {
            var e = kids[i]; seen++;
            if (/^(IMG|VIDEO|CANVAS|IFRAME|SVG|PICTURE|BUTTON|INPUT|TEXTAREA|SELECT)$/i.test(e.tagName)) continue;
            var r = e.getBoundingClientRect();
            if (r.width < w * 0.45 || r.height < h * 0.45) continue;
            if (!e.hasAttribute('data-tessera-clear') && solid(e) && getComputedStyle(e).backgroundImage === 'none' && getComputedStyle(e).position !== 'fixed') e.setAttribute('data-tessera-clear', '');
            line.push(e);
          }
        }
      }
      function soon() { if (!timer) timer = setTimeout(function () { timer = 0; tell(); sweep(); }, 500); }
      window.tesseraClear = function (now) {
        on = !!now;
        if (!style) {
          style = document.createElement('style');
          style.textContent = 'html, body, [data-tessera-clear] { background-color: transparent !important; } html, body { background-image: none !important; }';
          (document.head || document.documentElement).appendChild(style);
        }
        tell();
        style.disabled = !on;
        sweep();
      };
      function start() { tell(); new MutationObserver(soon).observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['class', 'style'] }); }
      if (document.body) start(); else document.addEventListener('DOMContentLoaded', start);
    })();
    """
}

/// WebKit checks every address against the list itself; the browser never sees them for that.
@MainActor
final class Blocker {
    static let shared = Blocker()
    private var list: WKContentRuleList?
    var onReady: () -> Void = {}

    func prepare() {
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "tessera", encodedContentRuleList: Browsing.blockList()) { [weak self] list, _ in
            MainActor.assumeIsolated {
                self?.list = list
                self?.onReady()
            }
        }
    }
    func apply(to w: WKWebView, _ on: Bool) {
        guard let list else { return }
        w.configuration.userContentController.remove(list)
        if on { w.configuration.userContentController.add(list) }
    }
}
