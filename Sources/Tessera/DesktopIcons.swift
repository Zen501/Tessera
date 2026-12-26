import AppKit
import CoreGraphics
import NewDockKit
import QuartzCore
import TesseraCore

/// Apps, files and folders on the desktop, in the style of Windows, the Mac or a Linux desktop.
/// Icons are only links: putting a file here never moves it.
@MainActor
final class DesktopIcons {
    static let trash = "trash:"

    private struct Style {
        var icon: CGFloat, cell: CGSize, flow: IconGrid.Flow, plate: CGFloat
        init(_ name: String, _ size: String) {
            let k: CGFloat = size == "small" ? 0.8 : size == "large" ? 1.3 : 1
            switch name {
            case "mac": icon = 64 * k; cell = CGSize(width: icon + 46, height: icon + 46); flow = .downFromRight; plate = 8
            case "linux": icon = 56 * k; cell = CGSize(width: icon + 50, height: icon + 52); flow = .acrossFromLeft; plate = 14
            default: icon = 48 * k; cell = CGSize(width: icon + 34, height: icon + 46); flow = .downFromLeft; plate = 3
            }
        }
    }

    private final class Icon {
        let id: String
        let root = CALayer(), plate = CALayer(), picture = CALayer(), label = CALayer(), pill = CALayer()
        var badge: CALayer?
        init(_ id: String) {
            self.id = id
            for l in [plate, picture, pill, label] { root.addSublayer(l) }
        }
    }

    /// Everything here is added to this layer, whose origin is the bottom left of the display.
    let layer = CALayer()
    private let band = CALayer()
    private var config = Config()
    private var theme = Theme.named("tide")
    private var bounds = CGRect.zero
    private var grid = IconGrid(area: .zero, size: CGSize(width: 80, height: 90), flow: .downFromLeft)
    private var style = Style("windows", "medium")
    private var icons: [String: Icon] = [:]
    private var order: [String] = []
    private var cells: [String: IconGrid.Cell] = [:]
    private var selected: Set<String> = [] { didSet { if selected != oldValue { paint() } } }
    private var hovered: String? { didSet { if hovered != oldValue { paint() } } }
    private var folderFiles: [String] = []
    private var folderTimer: Timer?
    private var scale: CGFloat = 2
    private var drawnKey = ""

    private enum Press { case icon(String, CGPoint, moved: Bool), band(CGPoint, Set<String>) }
    private var press: Press?

    var openInTerminal: (URL) -> Void = { _ in }
    var notify: (String, String) -> Void = { _, _ in }
    var closeWindows: (pid_t) -> Void = { _ in }

    init() {
        layer.addSublayer(band)
        band.isHidden = true
        band.borderWidth = 1
        band.cornerRadius = 2
        band.zPosition = 20
    }

    private var isOn: Bool { config.bool("icons:enabled") }

    // MARK: What's on the desktop

    private var pins: [String] {
        get {
            if let p = UserDefaults.standard.stringArray(forKey: "desktopPins") { return p }
            var start = [NSHomeDirectory(), NSHomeDirectory() + "/Applications/Tessera Terminal.app"]
            if let web = URL(string: "https://apple.com"), let browser = NSWorkspace.shared.urlForApplication(toOpen: web) { start.append(browser.path) }
            return start + ["/System/Applications/System Settings.app", Self.trash]
        }
        set { UserDefaults.standard.set(newValue, forKey: "desktopPins") }
    }

    private var cellsKey: String { "desktopCells." + config.text("icons:style") + (config.bool("desktop:infinite") ? ".endless" : "") }
    private var saved: [String: IconGrid.Cell] {
        get {
            (UserDefaults.standard.dictionary(forKey: cellsKey) as? [String: [Int]] ?? [:]).compactMapValues { $0.count == 2 ? IconGrid.Cell($0[0], $0[1]) : nil }
        }
        set { UserDefaults.standard.set(newValue.mapValues { [$0.column, $0.row] }, forKey: cellsKey) }
    }

    func add(_ urls: [URL], at p: CGPoint? = nil) {
        guard !urls.isEmpty else { return }
        var all = pins, places = saved
        for u in urls {
            let path = u.standardizedFileURL.path
            if !all.contains(path), !folderFiles.contains(path) { all.append(path) }
            if let p { places[path] = grid.cell(at: p) }
        }
        pins = all
        saved = places
        selected = Set(urls.map(\.standardizedFileURL.path))
        rebuild(animated: true)
    }

    /// Takes links off the desktop. Files from the Desktop folder are real, so they go to the Trash, where they can be put back.
    private func remove(_ ids: Set<String>) {
        pins = pins.filter { !ids.contains($0) }
        let files = folderFiles.filter(ids.contains).map { URL(fileURLWithPath: $0) }
        selected = []
        if files.isEmpty { rebuild(animated: true); return }
        NSWorkspace.shared.recycle(files) { [weak self] _, error in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let error { self?.notify("Couldn't move it to the Trash", error.localizedDescription) }
                    self?.readFolder()
                }
            }
        }
    }

    private func readFolder() {
        guard isOn, config.bool("icons:desktop_folder") else {
            if !folderFiles.isEmpty { folderFiles = []; rebuild(animated: true) }
            return
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let folder = NSHomeDirectory() + "/Desktop"
            let found = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { folder + "/" + $0 }
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, found != self.folderFiles else { return }
                    self.folderFiles = found
                    self.rebuild(animated: true)
                }
            }
        }
    }

    // MARK: Layout

    /// `area` and `blocked` use a top-left origin inside the display.
    func apply(_ c: Config, theme: Theme, size: CGSize, area: CGRect, blocked: [CGRect], scale: CGFloat) {
        let folder = c.bool("icons:desktop_folder") && c.bool("icons:enabled")
        config = c
        self.theme = theme
        self.scale = scale
        bounds = CGRect(origin: .zero, size: size)
        style = Style(c.text("icons:style"), c.text("icons:size"))
        grid = IconGrid(area: area.insetBy(dx: 12, dy: 12), size: style.cell, flow: style.flow, blocked: blocked, endless: c.bool("desktop:infinite"))
        if folder != (folderTimer != nil) {
            folderTimer?.invalidate()
            folderTimer = folder ? every(3) { [weak self] in self?.readFolder() } : nil
            readFolder()
        }
        rebuild(animated: !icons.isEmpty && c.bool("animations:enabled"))
    }

    private func rebuild(animated: Bool) {
        let key = [config.text("icons:style"), config.text("icons:size"), "\(theme.accentA)", "\(scale)"].joined(separator: " ")
        let redraw = key != drawnKey
        drawnKey = key
        order = isOn ? (pins.filter { $0 == Self.trash || FileManager.default.fileExists(atPath: $0) } + folderFiles.filter { !pins.contains($0) }) : []
        cells = grid.arrange(order, saved: saved)
        for (id, icon) in icons where cells[id] == nil {
            icons[id] = nil
            icon.root.opacity = 0
            after(0.3) { icon.root.removeFromSuperlayer() }
        }
        selected.formIntersection(cells.keys)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var fresh: [Icon] = []
        for id in order where cells[id] != nil {
            if icons[id] == nil {
                let i = Icon(id)
                icons[id] = i
                layer.addSublayer(i.root)
                i.root.opacity = 0
                i.root.frame = frame(id)
                fresh.append(i)
                draw(i)
            } else if redraw, let i = icons[id] { draw(i) }
        }
        CATransaction.commit()
        place(animated: animated)
        // They arrive one after another.
        for (n, i) in fresh.enumerated() { after(animated ? 0.02 : 0.3 + Double(min(n, 20)) * 0.035) { i.root.opacity = 1 } }
        paint()
    }

    private func frame(_ id: String) -> CGRect {
        guard let c = cells[id] else { return .zero }
        let f = grid.frame(c)
        return CGRect(x: f.minX, y: bounds.height - f.maxY, width: f.width, height: f.height)
    }

    private func place(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.35)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.2, 1))
        for (id, i) in icons {
            i.root.frame = frame(id)
            i.root.zPosition = 0
            i.root.opacity = i.root.opacity == 0 ? 0 : 1
        }
        CATransaction.commit()
    }

    // MARK: Drawing

    static func name(_ id: String) -> String {
        if id == trash { return L("Trash") }
        if id == NSHomeDirectory() { return NSFullUserName().isEmpty ? "Home" : NSFullUserName() }
        let n = FileManager.default.displayName(atPath: id)
        return n.hasSuffix(".app") ? String(n.dropLast(4)) : n
    }

    private static func picture(_ id: String) -> NSImage {
        let image = id == trash ? NSImage(named: NSImage.trashEmptyName) ?? NSImage() : NSWorkspace.shared.icon(forFile: id)
        image.size = CGSize(width: 128, height: 128)
        return image
    }

    private func draw(_ i: Icon) {
        let w = style.cell.width, h = style.cell.height, mac = config.text("icons:style") == "mac", windows = config.text("icons:style") == "windows"
        i.plate.frame = mac ? CGRect(x: (w - style.icon) / 2 - 5, y: h - style.icon - 11, width: style.icon + 10, height: style.icon + 10) : CGRect(x: 2, y: 2, width: w - 4, height: h - 4)
        i.plate.cornerRadius = style.plate
        i.picture.frame = CGRect(x: (w - style.icon) / 2, y: h - style.icon - 6, width: style.icon, height: style.icon)
        i.picture.contentsGravity = .resizeAspect
        i.picture.contentsScale = scale
        i.picture.contents = Self.picture(i.id).layerContents(forContentsScale: scale * style.icon / 128)
        if windows || mac {
            i.picture.shadowOpacity = 0
        } else {
            i.picture.shadowOpacity = 0.35
            i.picture.shadowRadius = 5
            i.picture.shadowOffset = CGSize(width: 0, height: -3)
        }

        let wrap = NSMutableParagraphStyle()
        wrap.alignment = .center
        wrap.lineBreakMode = .byWordWrapping
        let shade = NSShadow()
        shade.shadowColor = NSColor.black.withAlphaComponent(0.75)
        shade.shadowBlurRadius = 3
        shade.shadowOffset = CGSize(width: 0, height: -1)
        let text = NSAttributedString(string: Self.name(i.id), attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: mac ? .semibold : .medium), .foregroundColor: NSColor.white, .paragraphStyle: wrap, .shadow: shade,
        ])
        let room = CGSize(width: w - 6, height: h - style.icon - 10)
        // Long names break into two lines and end in dots.
        let needed = text.boundingRect(with: CGSize(width: room.width - 4, height: 200), options: [.usesLineFragmentOrigin]).size
        let size = CGSize(width: min(needed.width.rounded(.up) + 10, room.width), height: min(needed.height.rounded(.up) + 2, room.height))
        let image = NSImage(size: size, flipped: false) { r in
            text.draw(with: r.insetBy(dx: 2, dy: 0), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            return true
        }
        i.label.contentsScale = scale
        i.label.contents = image.layerContents(forContentsScale: scale)
        i.label.frame = CGRect(x: (w - size.width) / 2, y: h - style.icon - 10 - size.height, width: size.width, height: size.height)
        i.pill.frame = i.label.frame.insetBy(dx: 0, dy: -1)
        i.pill.cornerRadius = 4

        // Windows marks shortcuts with a little arrow.
        i.badge?.removeFromSuperlayer()
        i.badge = nil
        if windows, i.id.hasSuffix(".app") {
            let b = CALayer(), s = (style.icon * 0.3).rounded()
            let arrow = NSImage(size: CGSize(width: s, height: s), flipped: false) { r in
                NSColor.white.setFill()
                NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2).fill()
                let p = NSBezierPath(), k = s / 10
                p.move(to: CGPoint(x: 2.6 * k, y: 2.6 * k))
                p.line(to: CGPoint(x: 7.2 * k, y: 7.2 * k))
                p.move(to: CGPoint(x: 3.8 * k, y: 7.4 * k))
                p.line(to: CGPoint(x: 7.4 * k, y: 7.4 * k))
                p.line(to: CGPoint(x: 7.4 * k, y: 3.8 * k))
                p.lineWidth = 1.4 * k
                NSColor(srgbRed: 0.1, green: 0.42, blue: 0.85, alpha: 1).setStroke()
                p.stroke()
                return true
            }
            b.contents = arrow.layerContents(forContentsScale: scale)
            b.frame = CGRect(x: i.picture.frame.minX, y: i.picture.frame.minY, width: s, height: s)
            i.root.addSublayer(b)
            i.badge = b
        }
    }

    /// Selection and hover, the way each system shows them.
    private func paint() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        let accent = theme.accentA
        for (id, i) in icons {
            let on = selected.contains(id), over = hovered == id
            i.plate.borderWidth = 0
            i.pill.backgroundColor = nil
            switch config.text("icons:style") {
            case "mac":
                i.plate.backgroundColor = on ? NSColor.black.withAlphaComponent(0.28).cgColor : nil
                i.pill.backgroundColor = on ? accent.withAlphaComponent(0.85).cgColor : nil
            case "linux":
                i.plate.backgroundColor = on ? accent.withAlphaComponent(0.38).cgColor : over ? accent.withAlphaComponent(0.16).cgColor : nil
            default:
                i.plate.backgroundColor = on ? NSColor.white.withAlphaComponent(over ? 0.3 : 0.22).cgColor : over ? NSColor.white.withAlphaComponent(0.12).cgColor : nil
                i.plate.borderWidth = on || over ? 1 : 0
                i.plate.borderColor = NSColor.white.withAlphaComponent(on ? 0.35 : 0.18).cgColor
            }
        }
        band.backgroundColor = accent.withAlphaComponent(0.18).cgColor
        band.borderColor = accent.withAlphaComponent(0.8).cgColor
        CATransaction.commit()
    }

    // MARK: Mouse. Points have their origin at the bottom left of the display.

    private func icon(at p: CGPoint, besides skip: Set<String> = []) -> String? {
        icons.first { id, i in
            guard !skip.contains(id), cells[id] != nil else { return false }
            let f = frame(id)
            // The empty corners next to the name belong to the desktop.
            return f.insetBy(dx: 4, dy: 2).contains(p) && (p.y > f.maxY - style.icon - 10 || i.label.frame.offsetBy(dx: f.minX, dy: f.minY).insetBy(dx: -3, dy: -3).contains(p))
        }?.key
    }
    private func flipped(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: bounds.height - p.y) }

    func moved(_ p: CGPoint?) { hovered = p.flatMap { icon(at: $0) } }

    /// Returns true when the click was for an icon.
    func down(_ p: CGPoint, clicks: Int, adding: Bool) -> Bool {
        guard isOn else { return false }
        guard let id = icon(at: p) else {
            if !adding { selected = [] }
            press = .band(p, selected)
            return false
        }
        if clicks == 2 { press = nil; open(selected.contains(id) ? selected : [id]); return true }
        if adding { selected.formSymmetricDifference([id]) } else if !selected.contains(id) { selected = [id] }
        press = .icon(id, p, moved: false)
        return true
    }

    func dragged(_ p: CGPoint) {
        switch press {
        case .icon(let id, let start, let moved):
            guard moved || hypot(p.x - start.x, p.y - start.y) > 4 else { return }
            press = .icon(id, start, moved: true)
            hovered = icon(at: p, besides: selected)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for s in selected {
                guard let i = icons[s] else { continue }
                i.root.frame = frame(s).offsetBy(dx: p.x - start.x, dy: p.y - start.y)
                i.root.zPosition = 10
                i.root.opacity = 0.8
            }
            CATransaction.commit()
        case .band(let start, let before):
            let r = CGRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: abs(p.y - start.y))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            band.isHidden = r.width < 3 && r.height < 3
            band.frame = r
            CATransaction.commit()
            selected = before.union(icons.keys.filter { cells[$0] != nil && frame($0).insetBy(dx: 14, dy: 14).intersects(r) })
        case nil: break
        }
    }

    func up(_ p: CGPoint, adding: Bool) {
        defer { press = nil }
        switch press {
        case .icon(let id, let start, let moved):
            guard moved else {
                // A plain click on one of several selected icons keeps only that one.
                if !adding { selected = [id] }
                return
            }
            if let target = icon(at: p, besides: selected), drop(selected, on: target) { place(animated: true); return }
            let old = frame(id), middle = CGPoint(x: old.midX + p.x - start.x, y: old.midY + p.y - start.y)
            guard let from = cells[id] else { return }
            cells = grid.move(selected, in: cells, from: from, to: grid.cell(at: flipped(middle)))
            saved = saved.merging(cells) { _, new in new }
            place(animated: true)
        case .band: band.isHidden = true
        case nil: break
        }
    }

    /// Files dropped on an app open with it. Anything dropped on the Trash leaves the desktop.
    private func drop(_ ids: Set<String>, on target: String) -> Bool {
        if target == Self.trash { remove(ids.subtracting([Self.trash])); return true }
        let files = ids.filter { !$0.hasSuffix(".app") && $0 != Self.trash }.map { URL(fileURLWithPath: $0) }
        guard target.hasSuffix(".app"), !files.isEmpty else { return false }
        NSWorkspace.shared.open(files, withApplicationAt: URL(fileURLWithPath: target), configuration: NSWorkspace.OpenConfiguration())
        return true
    }

    /// Something dragged in from Finder or a launcher.
    func dropped(_ urls: [URL], at p: CGPoint) {
        if let target = icon(at: p), drop(Set(urls.map(\.path)), on: target) { return }
        add(urls, at: flipped(p))
    }

    private func open(_ ids: Set<String>) {
        for id in ids {
            if let i = icons[id] { launchEffect(i) }
            let url = URL(fileURLWithPath: id == Self.trash ? NSHomeDirectory() + "/.Trash" : id)
            if id.hasSuffix(".app") { NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) } else { NSWorkspace.shared.open(url) }
        }
    }

    /// The icon grows and fades, as if it came towards you.
    private func launchEffect(_ i: Icon) {
        guard config.bool("animations:enabled") else { return }
        let ghost = CALayer()
        ghost.contents = i.picture.contents
        ghost.contentsScale = scale
        ghost.frame = i.picture.frame.offsetBy(dx: i.root.frame.minX, dy: i.root.frame.minY)
        ghost.zPosition = 15
        ghost.opacity = 0
        layer.addSublayer(ghost)
        let grow = CABasicAnimation(keyPath: "transform.scale"), fade = CABasicAnimation(keyPath: "opacity")
        grow.fromValue = 1
        grow.toValue = 1.9
        fade.fromValue = 0.9
        fade.toValue = 0
        for a in [grow, fade] {
            a.duration = 0.38
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ghost.add(a, forKey: a.keyPath)
        }
        after(0.4) { ghost.removeFromSuperlayer() }
    }

    /// Shows the menu of an icon. Returns false when there's none at this point.
    func showMenu(at p: CGPoint) -> Bool {
        guard isOn, let id = icon(at: p) else { return false }
        if !selected.contains(id) { selected = [id] }
        let ids = selected
        var m = [MenuEntry("Open", symbol: "arrow.up.forward.app", keys: "↩") { [weak self] in self?.open(ids) }]
        var isFolder: ObjCBool = false
        if ids.count == 1, id != Self.trash, !id.hasSuffix(".app"), FileManager.default.fileExists(atPath: id, isDirectory: &isFolder), isFolder.boolValue {
            m.append(MenuEntry("Open in Terminal", symbol: "terminal") { [weak self] in self?.openInTerminal(URL(fileURLWithPath: id)) })
        }
        let real = ids.filter { $0 != Self.trash }
        let urls = real.map { URL(fileURLWithPath: $0) }, files = ids.filter(folderFiles.contains)
        var quick: [MenuEntry] = []
        if !real.isEmpty {
            let reveal: @MainActor () -> Void = { NSWorkspace.shared.activateFileViewerSelecting(urls) }
            let copy: @MainActor () -> Void = {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects(urls.map { $0 as NSURL })
            }
            quick = [MenuEntry("Copy", symbol: "doc.on.doc", run: copy), MenuEntry("Show in Finder", symbol: "folder", run: reveal)]
            m.append(MenuEntry("Show in Finder", symbol: "folder", run: reveal))
            m.append(MenuEntry("Copy Path", symbol: "link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(real.sorted().joined(separator: "\n"), forType: .string)
            })
        }
        m.append(.separator)
        let bin = files.count == ids.count
        let away: @MainActor () -> Void = { [weak self] in self?.remove(bin ? ids : ids.subtracting(files)) }
        if ids.count == 1, let id = ids.first, let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.standardizedFileURL.path == id }) {
            m += [MenuEntry("Close windows", symbol: "macwindow.badge.minus") { [weak self] in self?.closeWindows(app.processIdentifier) },
                  MenuEntry(AppExit.title(app), symbol: "xmark") { AppExit.quit(app) }, MenuEntry("Force quit", symbol: "bolt.fill") { _ = app.forceTerminate() }, .separator]
        }
        let last = MenuEntry(bin ? "Move to Trash" : "Remove from Desktop", symbol: bin ? "trash" : "minus.circle", run: away)
        if !quick.isEmpty { quick.append(MenuEntry(last.title, symbol: last.symbol, run: away)) }
        m.append(last)
        PopMenu.shared.show(m, quick: quick)
        return true
    }

    func lineUp() {
        saved = [:]
        rebuild(animated: true)
    }
}
