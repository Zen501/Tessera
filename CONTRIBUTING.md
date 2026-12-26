# Helping with Tessera

1. Run `swift test`. The tests cover `TesseraCore`, `TerminalCore`, `TerminalPTY` and `TesseraProbe`.
2. Build with `Install Tessera.command` and try your change on a real Mac.
3. Open a pull request that says what changes for the person using it.

Things to know:

- It has to build with Apple's command line tools alone, without Xcode. That rules out SwiftUI's `@State` with the newest SDK. Use `@StateObject private var x = Local(value)`.
- New text needs a line in `Sources/TesseraCore/Arabic.swift`.
- New settings go in `Config.swift` and `DefaultConfig.swift`, with a comment that explains them.
- Don't copy code from Caelestia (GPL) or other projects with another licence.

## Making a release

1. Set the new version in `Resources/Info.plist` and `Resources/Terminal-Info.plist`, and raise `CFBundleVersion` in both.
2. Add a `## <version>` section to `CHANGELOG.md`.
3. Commit and push, then make a release on GitHub with the new tag `v<version>`. Pushing the tag yourself works too.

The Release workflow builds the apps and adds them to the release. People see the new version in Settings > Updates.
