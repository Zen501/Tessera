import AppKit
import Combine
import CoreGraphics
import NewDockKit
import ScreenCaptureKit
import SwiftUI
import TesseraCore

/// The small picture of a window next to the bar.
@MainActor
final class PeekModel: ObservableObject {
    @Published private(set) var id: WindowID?
    @Published private(set) var title = ""
    @Published private(set) var app = ""
    @Published private(set) var pid: pid_t = 0
    @Published private(set) var picture: CGImage?
    @Published private(set) var isAllowed = true
    private var timer: Timer?, isBusy = false

    func show(_ new: WindowID, title: String, app: String, pid: pid_t) {
        if id != new { picture = nil }
        id = new; self.title = title; self.app = app; self.pid = pid
        isAllowed = CGPreflightScreenCaptureAccess()
        take()
        timer?.invalidate()
        timer = every(0.8) { [weak self] in self?.take() }
    }
    func stop() { timer?.invalidate(); timer = nil; id = nil }

    private func take() {
        guard isAllowed, !isBusy, let id else { return }
        isBusy = true
        Task { [weak self] in
            let image = await Snapshots.picture(of: id, width: 640)
            guard let self else { return }
            self.isBusy = false
            if self.id == id, let image { withAnimation(.easeOut(duration: 0.15)) { self.picture = image } }
        }
    }

    /// macOS shows its own question. Tessera only asks when you press the button.
    func ask() { CGRequestScreenCaptureAccess(); after(1) { [weak self] in self?.isAllowed = CGPreflightScreenCaptureAccess() } }
}

struct PeekView: View {
    static let size = CGSize(width: 344, height: 262)
    @ObservedObject var model: ShellModel
    @ObservedObject var peek: PeekModel
    private var look: Look { model.look }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(nsImage: model.icon(path: nil, pid: peek.pid)).resizable().frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(peek.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(peek.app).font(.system(size: 11)).foregroundStyle(look.dim).lineLimit(1)
                }
                Spacer(minLength: 0)
                HoverButton(look: look, radius: 13, help: "Close window", action: { if let id = peek.id { model.closeWindow(id); model.stopPeeking() } }) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(look.dim).frame(width: 26, height: 26)
                }
            }
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(look.surface.opacity(0.7))
                if let p = peek.picture {
                    Image(decorative: p, scale: 2).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous)).padding(5).transition(.opacity)
                } else if peek.isAllowed {
                    Image(nsImage: model.icon(path: nil, pid: peek.pid)).resizable().frame(width: 64, height: 64).opacity(0.8)
                } else {
                    VStack(spacing: 8) {
                        Text(L("To show the window here, macOS wants your permission to record the screen. Nothing is kept or sent.")).font(.system(size: 12)).foregroundStyle(look.dim).multilineTextAlignment(.center)
                        PillButton(look: look, title: "Show pictures of windows", filled: true) { peek.ask() }
                    }
                    .padding(14)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if peek.isAllowed, let id = peek.id { model.stopPeeking(); model.reveal(id) } }
        }
        .padding(14)
        .animation(model.animates ? FrameMotion.move : nil, value: peek.id)
    }
}
