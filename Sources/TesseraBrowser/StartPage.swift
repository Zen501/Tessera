import AppKit
import CoreGraphics
import SwiftUI
import TesseraCore

/// A new tab: your favorites, and nothing from the internet.
struct StartPage: View {
    @ObservedObject var model: BarModel
    @ObservedObject var settings: BrowserSettings
    @StateObject private var isIn = Local(false)
    private var text: Color { Color(nsColor: .hex(settings.text)) }
    private var accent: Color { Color(nsColor: .hex(settings.accent)) }

    var body: some View {
        VStack(spacing: 26) {
            Spacer(minLength: 20)
            VStack(spacing: 10) {
                Image(systemName: model.isPrivate ? "eyeglasses" : "globe").font(.system(size: 44, weight: .light)).foregroundStyle(accent)
                Text(L(model.isPrivate ? "Private window" : "Where to?")).font(.system(size: 26, weight: .semibold, design: .rounded))
                if model.isPrivate { Text(L("Nothing is kept after you close this window. Sites and your network can still see you.")).font(.system(size: 13)).opacity(0.65).multilineTextAlignment(.center) }
            }
            if settings.state.favorites.isEmpty {
                if !model.isPrivate { Text(L("Press the star in the address bar to keep a site here.")).font(.system(size: 13)).opacity(0.6) }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 124), spacing: 16)], spacing: 16) { ForEach(settings.state.favorites) { f in tile(f) } }.frame(maxWidth: 640)
            }
            Spacer(minLength: 20)
            Spacer(minLength: 0)
        }
        .foregroundStyle(text).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
        .scaleEffect(isIn.value ? 1 : 0.97).opacity(isIn.value ? 1 : 0)
        .onAppear { withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { isIn.value = true } }
        .environment(\.layoutDirection, Strings.isRightToLeft ? .rightToLeft : .leftToRight)
    }

    private func tile(_ f: BrowserState.Favorite) -> some View {
        let host = Browsing.shown(URL(string: f.url)), letter = (host.first ?? "?").uppercased()
        return Button { model.go(f.url) } label: {
            VStack(spacing: 8) {
                Text(letter).font(.system(size: 24, weight: .bold, design: .rounded)).foregroundStyle(accent)
                    .frame(width: 60, height: 60).background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(accent.opacity(0.16)))
                Text(f.title).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
            }
            .frame(width: 104, height: 100).contentShape(Rectangle())
        }
        .buttonStyle(BarButton(color: text)).help(host)
        .contextMenu { Button(L("Remove from favorites")) { settings.state.toggleFavorite(f.title, f.url) } }
    }
}

/// Said by the browser itself, never by the site.
struct ProblemView: View {
    let problem: Page.Problem
    @ObservedObject var model: BarModel
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: problem.symbol).font(.system(size: 40, weight: .light))
            Text(L(problem.title)).font(.system(size: 20, weight: .semibold))
            Text(L(problem.text)).font(.system(size: 13)).opacity(0.7).multilineTextAlignment(.center).frame(maxWidth: 400)
            if problem.canRetry { Button(L("Try again"), action: retry).controlSize(.large).padding(.top, 6) }
        }
        .foregroundStyle(Color(nsColor: .hex(model.text))).padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.layoutDirection, Strings.isRightToLeft ? .rightToLeft : .leftToRight)
    }
}
