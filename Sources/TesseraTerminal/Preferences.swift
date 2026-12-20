import AppKit
import SwiftUI
import TerminalCore
import TesseraCore
import UniformTypeIdentifiers

@MainActor
final class PreferencesModel: ObservableObject {
    @Published var config = TerminalConfig()
    var set: (String, String) -> Void = { _, _ in }
    var openFile: () -> Void = {}
    var setUpFish: () -> Void = {}

    func choosePicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try FetchPicture.keep(url.path) } catch {
            let alert = NSAlert()
            alert.messageText = "This picture can't be used"
            alert.informativeText = (error as? FetchPicture.Problem)?.description ?? error.localizedDescription
            alert.runModal()
        }
        objectWillChange.send()
    }
    func removePicture() { FetchPicture.remove(); objectWillChange.send() }

    /// Families whose letters all have the same width.
    static let families: [String] = {
        let names = NSFontManager.shared.availableFontNames(with: .fixedPitchFontMask) ?? []
        return Array(Set(names.compactMap { NSFont(name: $0, size: 12)?.familyName }.filter { !$0.hasPrefix(".") && !$0.contains("Emoji") })).sorted()
    }()
}

struct PreferencesView: View {
    @ObservedObject var model: PreferencesModel

    private func text(_ k: String) -> Binding<String> { Binding(get: { model.config.text(k) }, set: { model.set(k, $0) }) }
    private func flag(_ k: String) -> Binding<Bool> { Binding(get: { model.config.bool(k) }, set: { model.set(k, $0 ? "yes" : "no") }) }
    private func number(_ k: String, digits: Int = 2) -> Binding<Double> {
        Binding(get: { model.config.number(k) }, set: { v in
            let f = pow(10, Double(digits)), r = (v * f).rounded() / f
            model.set(k, r == r.rounded() ? String(Int(r)) : String(r))
        })
    }

    var body: some View {
        Form {
            Section("Shell") {
                LabeledContent("Shell") {
                    HStack {
                        Text(ShellChoice(model.config).name)
                        if ShellChoice.fish == nil { Button("Set Up fish…", action: model.setUpFish) }
                    }
                }
                Picker("At the start of a window", selection: text("greeting")) {
                    Text("Summary of this Mac").tag("fetch")
                    Text("Nothing").tag("none")
                    if !["fetch", "none"].contains(model.config.text("greeting")) { Text(model.config.text("greeting")).tag(model.config.text("greeting")) }
                }
            }
            Section {
                LabeledContent("Picture next to the summary") {
                    HStack {
                        Text(FetchPicture.current().map { ($0 as NSString).pathExtension.uppercased() } ?? "Tessera's tiles").foregroundStyle(.secondary)
                        Button("Choose…", action: model.choosePicture)
                        if FetchPicture.current() != nil { Button("Remove", action: model.removePicture) }
                    }
                }
            } footer: { Text("PNG, JPG or GIF, and GIFs move. In the shell: tesserafetch --keep picture.gif") }
            Section("Text") {
                Picker("Font", selection: text("font_family")) {
                    Text("System monospace").tag("monospace")
                    ForEach(PreferencesModel.families, id: \.self) { Text($0).tag($0) }
                    if !PreferencesModel.families.contains(model.config.text("font_family")), model.config.text("font_family") != "monospace" {
                        Text(model.config.text("font_family")).tag(model.config.text("font_family"))
                    }
                }
                row("Size", number("font_size", digits: 0), 8...30, "%.0f pt")
                row("Line height", number("line_height"), 0.9...1.6, "%.2f")
            }
            Section("Cursor") {
                Picker("Shape", selection: text("cursor_shape")) { Text("Beam").tag("beam"); Text("Block").tag("block"); Text("Underline").tag("underline") }.pickerStyle(.segmented)
                Toggle("Glide between places", isOn: flag("cursor_smooth"))
                Toggle("Leave a trail", isOn: Binding(get: { model.config.number("cursor_trail") > 0 }, set: { model.set("cursor_trail", $0 ? "1" : "0") }))
                Toggle("Blink", isOn: Binding(get: { model.config.number("cursor_blink_interval") != 0 }, set: { model.set("cursor_blink_interval", $0 ? "-1" : "0") }))
            }
            Section("Window") {
                Picker("Colors", selection: text("theme")) {
                    Text("Follow Tessera").tag("tessera")
                    ForEach(Scheme.named.map(\.name), id: \.self) { Text($0.capitalized).tag($0) }
                    Text("Classic").tag("none")
                }
                row("Opacity", number("background_opacity"), 0.3...1, "%.2f")
                row("Blur behind", number("background_blur", digits: 0), 0...80, "%.0f")
                row("Padding", Binding(get: { Double(model.config.number("window_padding_width")) }, set: { model.set("window_padding_width", String(Int($0))) }), 0...40, "%.0f")
                Toggle("Hide the title bar", isOn: Binding(get: { model.config.bool("hide_window_decorations") }, set: { model.set("hide_window_decorations", $0 ? "yes" : "no") }))
                Picker("Tabs", selection: text("tab_bar_edge")) { Text("Top").tag("top"); Text("Bottom").tag("bottom") }.pickerStyle(.segmented)
                Toggle("Animations", isOn: flag("animations"))
                Toggle("Smooth scrolling", isOn: flag("smooth_scroll"))
            }
            Section("Keys and mouse") {
                Picker("Option key", selection: text("macos_option_as_alt")) { Text("Types special characters").tag("no"); Text("Works as Alt").tag("yes"); Text("Left one is Alt").tag("left"); Text("Right one is Alt").tag("right") }
                Toggle("Copy as soon as text is selected", isOn: Binding(get: { model.config.text("copy_on_select") != "no" }, set: { model.set("copy_on_select", $0 ? "clipboard" : "no") }))
            }
            Section {
                ForEach(model.config.problems, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                Button("Edit terminal.conf…", action: model.openFile)
            } footer: { Text("The file uses kitty's options and shortcuts, so themes and settings made for kitty work here. It reloads when you save it.") }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 620)
    }

    private func row(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ format: String) -> some View {
        LabeledContent(name) {
            HStack {
                Slider(value: value, in: range).labelsHidden().accessibilityLabel(name)
                Text(String(format: format, value.wrappedValue)).monospacedDigit().foregroundStyle(.secondary).frame(width: 46, alignment: .trailing)
            }
            .frame(width: 240)
        }
    }
}
