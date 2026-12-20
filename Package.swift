// swift-tools-version:5.10
import PackageDescription

var targets: [Target] = [
    // Pure logic: tiling, workspaces, config. Has no AppKit dependency, so it can be unit-tested anywhere.
    .target(name: "TesseraCore"),
    .testTarget(name: "TesseraCoreTests", dependencies: ["TesseraCore"]),
    // The terminal's memory and parser, equally free of AppKit.
    .target(name: "TerminalCore"),
    .testTarget(name: "TerminalCoreTests", dependencies: ["TerminalCore"]),
    // Starts the shell. In C, because Swift isn't safe to run between fork and exec.
    .target(name: "TerminalPTY"),
    .testTarget(name: "TerminalPTYTests", dependencies: ["TerminalPTY"]),
]
var products: [Product] = [.library(name: "TesseraCore", targets: ["TesseraCore"])]

#if os(macOS)
// The taskbar and Start menu. Its own module, so its names can't clash with the shell's.
targets.append(.target(name: "NewDockKit"))
targets.append(.executableTarget(name: "Tessera", dependencies: ["TesseraCore", "TerminalCore", "NewDockKit"]))
// The terminal is an app of its own: programs it starts must not inherit Tessera's Accessibility permission.
targets.append(.executableTarget(name: "TesseraTerminal", dependencies: ["TesseraCore", "TerminalCore", "TerminalPTY"]))
products += [.executable(name: "Tessera", targets: ["Tessera"]), .executable(name: "TesseraTerminal", targets: ["TesseraTerminal"])]
#endif

let package = Package(
    name: "Tessera",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
