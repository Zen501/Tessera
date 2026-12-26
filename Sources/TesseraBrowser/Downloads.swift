import AppKit
import Combine
import Foundation
import SwiftUI
import TesseraCore
import WebKit

/// Files only come after you said yes, only into Downloads, and nothing is ever opened by itself.
@MainActor
final class Downloads: NSObject, ObservableObject, WKDownloadDelegate {
    static let shared = Downloads()
    enum Stage: Equatable { case running, done, failed }
    struct Item: Identifiable {
        let id = UUID()
        var name: String, file: URL?, stage = Stage.running, part = 0.0
        var download: WKDownload?
    }
    @Published private(set) var items: [Item] = []
    private var sources: [ObjectIdentifier: (host: String, window: NSWindow?)] = [:]
    private var timer: Timer?

    func take(_ d: WKDownload, from url: URL?, window: NSWindow?) {
        sources[ObjectIdentifier(d)] = (Browsing.shown(url), window)
        d.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let key = ObjectIdentifier(download), from = sources[key], name = Browsing.fileName(suggestedFilename), isProgram = Browsing.isProgram(name)
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        let size = response.expectedContentLength > 0 ? " (" + ByteCountFormatter.string(fromByteCount: response.expectedContentLength, countStyle: .file) + ")" : ""
        let a = NSAlert()
        a.messageText = L("Download “%@”?", name + size)
        a.informativeText = L("From %@", from.map { $0.host.isEmpty ? L("this page") : $0.host } ?? L("this page")) + (isProgram ? "\n\n" + L("This can run on your Mac or change it. Only take it if you know where it's from.") : "")
        if isProgram { a.alertStyle = .critical }
        a.addButton(withTitle: L("Cancel"))
        a.addButton(withTitle: L("Download"))
        guard let w = from?.window ?? NSApp.keyWindow, await a.beginSheetModal(for: w) == .alertSecondButtonReturn else { sources[key] = nil; return nil }
        let free = Browsing.freeName(name) { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }, file = folder.appendingPathComponent(free)
        items.insert(Item(name: free, file: file, download: download), at: 0)
        if items.count > 30 { items.removeLast(items.count - 30) }
        watch()
        return file
    }

    func downloadDidFinish(_ download: WKDownload) { end(download, .done) }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) { end(download, .failed) }

    private func end(_ d: WKDownload, _ stage: Stage) {
        sources[ObjectIdentifier(d)] = nil
        guard let i = items.firstIndex(where: { $0.download === d }) else { return }
        items[i].stage = stage
        items[i].part = stage == .done ? 1 : items[i].part
        items[i].download = nil
    }

    private func watch() {
        guard timer == nil else { return }
        timer = every(0.3) { [weak self] in
            guard let self else { return }
            for i in self.items.indices { if let d = self.items[i].download { self.items[i].part = d.progress.fractionCompleted } }
            if !self.isRunning { self.timer?.invalidate(); self.timer = nil }
        }
    }
    var isRunning: Bool { items.contains { $0.stage == .running } }

    func cancel(_ item: Item) { item.download?.cancel { _ in } }
    func show(_ item: Item) { if let f = item.file, FileManager.default.fileExists(atPath: f.path) { NSWorkspace.shared.activateFileViewerSelecting([f]) } }
    func clear() { items.removeAll { $0.stage != .running } }
}
