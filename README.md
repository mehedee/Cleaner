# Cleaner

A native Mac app that finds reclaimable disk space and cleans it, shows your disk as a map you can explore, uninstalls apps, shows what grew since an earlier scan and what your developer tools keep, and helps you free memory. Requires macOS 14 or later.

## Install

1. Download the DMG from the latest release, open it and drag Cleaner to Applications.
2. Open it. The app is signed by WorkersLab LLC and notarized by Apple.
3. For a complete scan, turn on Full Disk Access: System Settings, Privacy & Security, Full Disk Access, then switch on Cleaner and reopen it.

## Settings

Open Settings from the sidebar or with Command-comma: five glass themes (Onyx, Graphite, Cobalt, Frost, Bloom) or automatic, what a scan offers, and whether scans are remembered. Reduce transparency in System Settings makes every theme solid.

## Code

- `App/` is the SwiftUI interface.
- `Packages/CleanerCore/` holds the scanner, the list of cleanable locations and the only code that deletes anything (`Remover.swift`). `Uninstaller.swift` finds apps and their files and only moves things to the Trash. `Memory.swift` reads memory use and `Developer.swift` lists build output and tool storage; neither changes anything. `HiddenStorage.swift` finds caches apps keep beside your data, `Unfinished.swift` picks up a clean-up that was cut off, and `ScanHistory.swift` remembers folder sizes.
- `App/Support/Look.swift` holds the themes and settings. `App/AppIcon.icon` is the icon in layers, for Icon Composer.
- `docs/design/preview-2.html` is the approved design and `docs/design/plan-2.md` the plan behind it.

## Commands

- Create the Xcode project: `xcodegen generate` (install with `brew install xcodegen`)
- Test: `cd Packages/CleanerCore && swift test`
- Build the DMG: `Tools/package.sh` (needs Xcode, XcodeGen and a Developer ID certificate; set `NOTARY_PROFILE` to notarize)
- Read-only scan from the command line: `swift run -c release scancheck ~ --list` (add `--apps` to see what the uninstaller would match)
- Test tour against a throwaway folder: build with `SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEMO`, then set `CLEANER_HOME` and `CLEANER_SHOTS`. Give it its own `PRODUCT_BUNDLE_IDENTIFIER`, because the tour changes settings.

## Safety rules

- Safe items are rebuildable caches and build data. Logs wait for your review. Auto Clean touches nothing else and skips apps that are open.
- Every item is checked again at the moment it is deleted, without following links, and only the very item that was shown can go.
- Caches hidden inside an app are found by their exact names, only in folders laid out the way that kind of app does it, and never while the app is open. Sign-ins, history and settings are never offered, and offline website data waits for your review. Folder names not yet checked on a real app wait for your review.
- If a clean-up is cut off, the next start offers to finish it. Cleaner only touches leftovers it wrote down itself.
- Temporary items are offered only when nothing inside was touched for a day and no program has them open.
- Large files, your own folders and apps only ever go to the Trash, with Undo.
- The map never offers to move your Library, hidden items, main folders such as Documents, iCloud items or anything outside your home folder.
- Uninstalling keeps settings and data unless you choose otherwise. Files matched by name alone are never ticked for you.
- Apple apps, apps with background services, data another copy still uses, and storage shared between apps are left alone.
- Docker storage is never removed. Commands for developer tools are shown to copy; Cleaner never runs them.
- Memory: Cleaner asks apps to quit the way their own Quit command does, after you confirm. It never forces one to close, never clears caches macOS manages, and never reads command lines.
- The activity list is kept only while the app is open. Scan history holds folder names and sizes for 90 days on this Mac, never file names, and can be cleared or turned off.

## License

[MIT](LICENSE).
