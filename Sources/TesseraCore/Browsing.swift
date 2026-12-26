import Foundation

/// What the browser decides without WebKit, so it can be tested: where an address leads, what a file may be called,
/// what's blocked.
public enum Browsing {
    // MARK: Addresses

    public static let engines: [(id: String, name: String, search: String)] = [
        ("duckduckgo", "DuckDuckGo", "https://duckduckgo.com/"), ("brave", "Brave Search", "https://search.brave.com/search"),
        ("google", "Google", "https://www.google.com/search"), ("bing", "Bing", "https://www.bing.com/search"),
    ]

    /// Where typed text leads: to a site if it looks like one, otherwise to a search. Never to a file or a script.
    public static func destination(_ typed: String, engine: String = "duckduckgo") -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return site(text) ?? search(text, engine)
    }

    static func search(_ text: String, _ engine: String) -> URL? {
        var c = URLComponents(string: (engines.first { $0.id == engine } ?? engines[0]).search)
        c?.queryItems = [URLQueryItem(name: "q", value: text)]
        // A plus would be read as a space.
        let query = c?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        c?.percentEncodedQuery = query
        return c?.url
    }

    static func site(_ text: String) -> URL? {
        guard !text.contains(where: \.isWhitespace) else { return nil }
        let low = text.lowercased()
        if low.hasPrefix("http://") || low.hasPrefix("https://") {
            guard let u = URL(string: text), let h = u.host, !h.isEmpty else { return nil }
            return u
        }
        let end = text.firstIndex { "/?#".contains($0) } ?? text.endIndex, place = text[..<end].split(separator: ":", omittingEmptySubsequences: false)
        guard let host = place.first.map(String.init), !host.isEmpty, place.count <= 2, !host.contains("@") else { return nil }
        if place.count == 2 { guard let port = Int(place[1]), (1...65535).contains(port) else { return nil } }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init), isLocal = host.lowercased() == "localhost"
        let isNumber = parts.count == 4 && parts.allSatisfy { Int($0).map { (0...255).contains($0) } ?? false }
        guard parts.allSatisfy({ !$0.isEmpty && $0.count < 64 && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }) else { return nil }
        // "3.5" and "v1.2" are for searching; the last part of a real name has letters only.
        guard isLocal || isNumber || (parts.count > 1 && parts.last!.count > 1 && (parts.last!.allSatisfy(\.isLetter) || parts.last!.lowercased().hasPrefix("xn--"))) else { return nil }
        return URL(string: (isLocal || isNumber ? "http://" : "https://") + text)
    }

    /// What the address bar shows while you aren't typing: only the name that says whose site it is.
    public static func shown(_ url: URL?) -> String {
        guard let host = url?.host, !host.isEmpty else { return "" }
        return (host.hasPrefix("www.") ? String(host.dropFirst(4)) : host) + (url?.port.map { ":\($0)" } ?? "")
    }

    public enum Way: Equatable, Sendable {
        case go, ask, refuse
    }
    /// What happens with a link. Other apps are only opened after a question, and only if you pressed something.
    public static func way(_ url: URL, isMain: Bool, isPressed: Bool) -> Way {
        switch url.scheme?.lowercased() ?? "" {
        case "http", "https", "blob": return .go
        case "about": return ["about:blank", "about:srcdoc"].contains(url.absoluteString.lowercased()) ? .go : .refuse
        // A whole page inside its own address can pretend to be any site.
        case "data": return isMain ? .refuse : .go
        case "", "file", "javascript", "applescript", "x-apple.systempreferences", "ssh", "smb", "afp", "ftp", "vnc", "tessera": return .refuse
        default: return isMain && isPressed ? .ask : .refuse
        }
    }

    // MARK: Not the place for it

    public enum Care: Equatable, Sendable { case mail, bank }

    private static let mail = ["mail.google.com", "gmail.com", "outlook.com", "outlook.live.com", "outlook.office.com", "outlook.office365.com", "hotmail.com", "login.live.com", "login.microsoftonline.com",
                               "mail.yahoo.com", "login.yahoo.com", "mail.aol.com", "icloud.com", "proton.me", "protonmail.com", "mail.zoho.com", "gmx.com", "gmx.net", "mail.com", "fastmail.com", "tutanota.com", "tuta.com"]
    private static let money = ["paypal.com", "wise.com", "revolut.com", "n26.com", "venmo.com", "cash.app", "coinbase.com", "binance.com", "kraken.com", "chase.com", "wellsfargo.com", "citi.com", "hsbc.com", "capitalone.com", "barclays.co.uk", "americanexpress.com",
                                "alahli.com", "sab.com", "alfransi.com.sa", "anb.com.sa", "alinma.com", "baj.com.sa", "stcpay.com.sa", "urpay.com.sa"]

    /// Email and banks belong into the browser you trust most. This one is for videos and music, so it warns before it goes there.
    public static func care(_ url: URL) -> Care? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host?.lowercased() else { return nil }
        func among(_ all: [String]) -> Bool { all.contains { host == $0 || host.hasSuffix("." + $0) } }
        if among(mail) { return .mail }
        // Signing in to Google opens the mail too. YouTube only looks in there quickly to see who you are, and that's fine.
        if host == "accounts.google.com" {
            let path = url.path.lowercased(), query = url.query?.lowercased() ?? ""
            if path.contains("signin") || path.contains("addsession") || path.contains("interactivelogin") { return .mail }
            return path.contains("servicelogin") && !query.contains("passive=true") ? .mail : nil
        }
        if among(money) { return .bank }
        let parts = host.split(separator: ".")
        return parts.last == "bank" || parts.dropLast().contains { $0.hasPrefix("bank") || $0.hasSuffix("bank") || $0.hasSuffix("banking") } ? .bank : nil
    }

    // MARK: Files

    /// A name that can't lead out of the folder, hide, or pretend to be another kind of file.
    public static func fileName(_ suggested: String) -> String {
        // Some letters turn the direction of what follows, so "exe.fdp" can look like "pdf.exe".
        let tricks: Set<UInt32> = Set(0x202A...0x202E).union(0x2066...0x2069).union([0x200E, 0x200F, 0x061C, 0xFEFF])
        var s = String(String.UnicodeScalarView(suggested.unicodeScalars.filter { !tricks.contains($0.value) && $0.value >= 32 && $0.value != 127 }))
        s = s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: "\\", with: "-").trimmingCharacters(in: .whitespaces)
        while s.hasPrefix(".") { s.removeFirst() }
        if s.count > 120 {
            let n = s as NSString, end = n.pathExtension
            s = String(n.deletingPathExtension.prefix(100)) + (end.isEmpty || end.count > 12 ? "" : "." + end)
        }
        return s.isEmpty ? "download" : s
    }

    /// "name.pdf", or "name 2.pdf" if that's taken.
    public static func freeName(_ name: String, taken: (String) -> Bool) -> String {
        guard taken(name) else { return name }
        let n = name as NSString, end = n.pathExtension, base = n.deletingPathExtension
        for i in 2...9999 { let new = "\(base) \(i)" + (end.isEmpty ? "" : "." + end); if !taken(new) { return new } }
        return UUID().uuidString + (end.isEmpty ? "" : "." + end)
    }

    /// Something that can do things on the Mac when it's opened.
    public static func isProgram(_ name: String) -> Bool {
        ["app", "pkg", "mpkg", "dmg", "command", "sh", "zsh", "bash", "tool", "terminal", "scpt", "scptd", "applescript", "workflow", "action", "jar", "py", "rb", "pl", "js", "exe", "msi", "bat", "iso", "webloc", "inetloc", "fileloc", "mobileconfig", "shortcut", "prefpane", "kext", "saver", "service", "osax", "plugin", "qlgenerator"].contains((name as NSString).pathExtension.lowercased())
    }

    // MARK: Colors

    /// Tessera's colors, from the file it writes for its own apps.
    public static func colors(_ text: String) -> (back: Int, text: Int, accent: Int)? {
        var found: [String: Int] = [:]
        for l in text.split(separator: "\n") {
            let w = l.split(whereSeparator: \.isWhitespace)
            if w.count == 2, w[1].hasPrefix("#"), w[1].count == 7, let v = Int(w[1].dropFirst(), radix: 16) { found[String(w[0])] = v }
        }
        guard let b = found["background"], let f = found["foreground"] else { return nil }
        return (b, f, found["cursor"] ?? f)
    }

    /// `rgb(1, 2, 3)` or `rgba(…)` as a page tells it. nil if it's see-through already or anything else.
    public static func pageColor(_ css: String) -> Int? {
        guard css.count < 80, css.hasPrefix("rgb(") || css.hasPrefix("rgba("), css.hasSuffix(")"), let open = css.firstIndex(of: "(") else { return nil }
        let n = css[css.index(after: open)...].dropLast().split { ", /".contains($0) }.compactMap { Double($0) }
        guard n.count == 3 || (n.count == 4 && n[3] > 0.5), n.prefix(3).allSatisfy({ (0...255).contains($0) }) else { return nil }
        return Int(n[0].rounded()) << 16 | Int(n[1].rounded()) << 8 | Int(n[2].rounded())
    }

    // MARK: Blocking

    /// Companies that only show ads or follow people from site to site. Blocked on every site but their own.
    public static let blocked = """
    doubleclick.net googlesyndication.com googleadservices.com google-analytics.com googletagservices.com adservice.google.com
    2mdn.net amazon-adsystem.com adnxs.com adsrvr.org criteo.com criteo.net taboola.com outbrain.com pubmatic.com rubiconproject.com
    openx.net casalemedia.com indexww.com smartadserver.com adform.net bidswitch.net sharethrough.com triplelift.com 3lift.com teads.tv
    media.net revcontent.com mgid.com zemanta.com spotxchange.com spotx.tv yieldmo.com gumgum.com sovrn.com lijit.com contextweb.com
    advertising.com adcolony.com applovin.com unityads.unity3d.com inmobi.com moatads.com doubleverify.com adsafeprotected.com
    scorecardresearch.com quantserve.com quantcount.com krxd.net bluekai.com demdex.net everesttech.net omtrdc.net agkn.com rlcdn.com
    mathtag.com turn.com tapad.com crwdcntrl.net exelator.com eyeota.net bizographics.com hotjar.com mouseflow.com fullstory.com
    clarity.ms luckyorange.com crazyegg.com chartbeat.com chartbeat.net mixpanel.com amplitude.com segment.io segment.com branch.io
    adjust.com appsflyer.com kochava.com popads.net popcash.net propellerads.com onclickads.net exoclick.com juicyads.com trafficjunky.net
    adsterra.com hilltopads.net clickadu.com coinhive.com coin-hive.com bat.bing.com ads-twitter.com analytics.tiktok.com
    """.split(whereSeparator: \.isWhitespace).map(String.init)

    /// The list in the form WebKit wants.
    public static func blockList() -> String {
        var rules = blocked.map { d in
            "{\"trigger\":{\"url-filter\":\"^https?://+([^:/]+\\\\.)?\(d.replacingOccurrences(of: ".", with: "\\\\."))[:/]\",\"load-type\":[\"third-party\"]},\"action\":{\"type\":\"block\"}}"
        }
        rules.append("{\"trigger\":{\"url-filter\":\".*\"},\"action\":{\"type\":\"css-display-none\",\"selector\":\"ins.adsbygoogle, [id^='google_ads_iframe'], [id^='div-gpt-ad'], [id^='taboola-'], .OUTBRAIN\"}}")
        return "[" + rules.joined(separator: ",") + "]"
    }
}

/// What the browser remembers. No passwords, and no list of the sites you've been to.
public struct BrowserState: Codable, Equatable, Sendable {
    public struct Favorite: Codable, Equatable, Sendable, Identifiable {
        public var id: String { url }
        public var title: String, url: String
        public init(title: String, url: String) { self.title = title; self.url = url }
    }
    public var favorites: [Favorite] = []
    /// The tabs that were open last time.
    public var tabs: [String] = []
    public var engine = "duckduckgo"
    /// 0 is solid, 1 is clear.
    public var clearness = 0.2
    public var isFrosted = true
    /// Pages lose their own background too, not only the bar above them.
    public var clearsPages = true
    public var blocks = true
    /// You've read what this browser is for.
    public var knowsLimits = false
    public init() {}

    /// Files from older versions lack the newer things.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self), s = BrowserState()
        favorites = (try? c.decode([Favorite].self, forKey: .favorites)) ?? s.favorites
        tabs = (try? c.decode([String].self, forKey: .tabs)) ?? s.tabs
        engine = (try? c.decode(String.self, forKey: .engine)) ?? s.engine
        clearness = min(max((try? c.decode(Double.self, forKey: .clearness)) ?? s.clearness, 0), 1)
        isFrosted = (try? c.decode(Bool.self, forKey: .isFrosted)) ?? s.isFrosted
        clearsPages = (try? c.decode(Bool.self, forKey: .clearsPages)) ?? s.clearsPages
        blocks = (try? c.decode(Bool.self, forKey: .blocks)) ?? s.blocks
        knowsLimits = (try? c.decode(Bool.self, forKey: .knowsLimits)) ?? s.knowsLimits
    }

    public mutating func toggleFavorite(_ title: String, _ url: String) {
        if favorites.contains(where: { $0.url == url }) { favorites.removeAll { $0.url == url } } else { favorites.append(Favorite(title: title.isEmpty ? url : String(title.prefix(80)), url: url)) }
    }
}
