import CoreGraphics
import SwiftUI
import TesseraCore

/// The way home from the Mac's own desktop.
struct BackPill: View {
    static let size = CGSize(width: 250, height: 70)
    @ObservedObject var model: ShellModel
    let keys: String
    private var look: Look { model.look }

    var body: some View {
        HoverButton(look: look, radius: 21, help: "Back to Tessera", action: { model.perform(.toggleDesktop) }) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.uturn.backward.circle.fill").font(.system(size: 19)).foregroundStyle(look.accent)
                Text(L("Back to Tessera")).font(.system(size: 13, weight: .semibold))
                if !keys.isEmpty { Text(keys).font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundStyle(look.dim) }
            }
            .padding(.horizontal, 16).frame(height: 42)
        }
        .foregroundStyle(look.text)
        .panel(look, radius: 21)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
