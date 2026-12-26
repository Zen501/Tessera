import Darwin
import Foundation
import TerminalCore
import TesseraCore
import TesseraProbe

/// Collects what the greeting and the `tesserafetch` command show.
enum Fetch {
    static let command = "tesserafetch"

    private static func system(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var out = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &out, &size, nil, 0) == 0 else { return "" }
        return String(cString: out)
    }

    private static func count(_ name: String) -> Int64 {
        var value: Int64 = 0, size = MemoryLayout<Int64>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : 0
    }

    private static var uptime: String {
        var boot = timeval(), size = MemoryLayout<timeval>.stride
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 else { return "" }
        let minutes = max(0, Int(Date().timeIntervalSince1970) - Int(boot.tv_sec)) / 60
        let d = minutes / 1440, h = minutes / 60 % 24, m = minutes % 60
        return [(d, "d"), (h, "h"), (m, "m")].filter { $0.0 > 0 }.map { "\($0.0)\($0.1)" }.joined(separator: " ")
    }

    /// What's in use: everything except free pages and copies of files that could be dropped at once.
    private static var memory: String {
        let all = Int64(ProcessInfo.processInfo.physicalMemory), page = Int64(sysconf(Int32(_SC_PAGESIZE)))
        let spare = ["vm.page_free_count", "vm.page_pageable_external_count", "vm.page_purgeable_count"].map(count).reduce(0, +) * page
        func short(_ v: Int64) -> String { String(format: "%.1f", Double(v) / 1_073_741_824) }
        return spare > 0 && spare < all ? "\(short(all - spare)) / \(short(all)) GB" : "\(short(all)) GB"
    }

    static func facts(shell: String, theme: String?) -> [(name: String, value: String)] {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let disk = (try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        let packages = ["/opt/homebrew/Cellar", "/usr/local/Cellar"].compactMap { try? FileManager.default.contentsOfDirectory(atPath: $0).count }.reduce(0, +)
        return [
            ("os", "macOS \(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")),
            ("host", system("hw.model")),
            ("chip", system("machdep.cpu.brand_string")),
            ("kernel", "Darwin " + system("kern.osrelease")),
            ("uptime", uptime),
            ("pkgs", packages > 0 ? "\(packages)" : ""),
            ("memory", memory),
            ("disk", disk.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) + " free" } ?? ""),
            ("shell", shell),
            ("wm", "Tessera"),
            ("theme", theme ?? ""),
        ]
    }

    private static var title: String { NSUserName() + "@" + (Host.current().localizedName ?? "Mac") }

    static func picture(_ path: String?, _ language: Greeting.Picture.Language = .iterm) -> Greeting.Picture? {
        path.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }.flatMap { ImageHeader.size($0) == nil ? nil : Greeting.Picture(data: $0, language: language) }
    }

    @MainActor
    static func text(shell: ShellChoice, theme: String, columns: Int, cell: (width: Double, height: Double)) -> String {
        let note = shell.name == "fish" || ShellChoice.fish != nil ? nil : "fish isn't installed yet, so this is \(shell.name). Choose Shell > Set Up fish to add it."
        return Greeting.text(title: title, facts: facts(shell: shell.name, theme: theme), note: note, columns: columns, picture: picture(FetchPicture.current()), cell: cell)
    }

    // MARK: The command

    private static let usage = """
    usage: tesserafetch [picture] [options]

      tesserafetch                   a summary of this Mac
      tesserafetch cat.gif           the same, next to this picture (PNG, JPG, GIF, WebP)
      tesserafetch --keep cat.gif    use this picture from now on: here, in new windows,
                                     on the dashboard and on the lock screen
      tesserafetch --forget          back to Tessera's tiles
      tesserafetch --cpu             what's inside this Mac's chip, like cpufetch
      --retro                        with --cpu: plain letters
      --rows <number>                how tall the picture is
      --no-picture                   text only
    """

    static func run(_ words: [String]) -> Int32 {
        var file: String?, rows: Int?, plain = false, chip = false, retro = false, rest = words[...]
        func fail(_ s: String) -> Int32 { FileHandle.standardError.write(Data("tesserafetch: \(s)\n".utf8)); return 1 }
        while let w = rest.popFirst() {
            switch w {
            case "-h", "--help": print(usage); return 0
            case "--forget": FetchPicture.remove()
            case "--no-picture": plain = true
            case "--cpu": chip = true
            case "--retro": retro = true
            case "--rows":
                guard let n = rest.popFirst().flatMap({ Int($0) }), (3...60).contains(n) else { return fail("--rows needs a number from 3 to 60") }
                rows = n
            case "--keep":
                guard let f = rest.popFirst() else { return fail("--keep needs a picture") }
                do { try FetchPicture.keep((f as NSString).expandingTildeInPath) } catch { return fail((error as? FetchPicture.Problem)?.description ?? error.localizedDescription) }
            default:
                guard !w.hasPrefix("-") else { return fail("unknown option \(w). Try --help") }
                file = (w as NSString).expandingTildeInPath
                guard ImageHeader.size((try? Data(contentsOf: URL(fileURLWithPath: file ?? ""))) ?? Data()) != nil else { return fail("can't read a picture from \(w)") }
            }
        }
        var size = winsize()
        let known = ioctl(1, UInt(TIOCGWINSZ), &size) == 0 && size.ws_col > 0, columns = known ? Int(size.ws_col) : 80
        if chip {
            var clocks = [UInt64](repeating: 0, count: 4)
            let n = Int(tprobe_clocks(&clocks, 4))
            print(Processor.mine(clocks: clocks.prefix(n).map(Double.init)).text(retro ? .retro : .fancy, columns: columns, colors: isatty(1) == 1), terminator: "")
            return 0
        }
        let cell = known && size.ws_xpixel > 0 && size.ws_row > 0 ? (width: Double(size.ws_xpixel) / Double(size.ws_col), height: Double(size.ws_ypixel) / Double(size.ws_row)) : (width: 8.0, height: 17.0)
        // Other terminals understand one of the two, or neither.
        let env = ProcessInfo.processInfo.environment, program = env["TERM_PROGRAM"] ?? "", kind = env["TERM"] ?? ""
        let path = file ?? FetchPicture.current()
        var language: Greeting.Picture.Language?
        if ["TesseraTerminal", "iTerm.app", "WezTerm"].contains(program) { language = .iterm }
        else if kind.contains("kitty") || kind.contains("ghostty") || program == "ghostty", path?.lowercased().hasSuffix(".png") == true { language = .kitty }
        let shell = ((env["SHELL"] ?? "") as NSString).lastPathComponent
        print(Greeting.text(title: title, facts: facts(shell: shell, theme: nil), columns: columns, picture: plain || isatty(1) == 0 ? nil : language.flatMap { picture(path, $0) }, rows: rows, cell: cell), terminator: "")
        return 0
    }
}
