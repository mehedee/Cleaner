# Cleaner

A native Mac app that finds reclaimable disk space and cleans it, shows your disk as a map you can explore, and uninstalls apps. Requires macOS 14 or later.

## Install

1. Download the DMG from the latest release, open it and drag Cleaner to Applications.
2. The app is signed but not yet notarized by Apple, so macOS blocks it the first time. Open System Settings, then Privacy & Security, and choose Open Anyway.
3. For a complete scan, turn on Full Disk Access: System Settings, Privacy & Security, Full Disk Access, then switch on Cleaner and reopen it.

## Code

- `App/` is the SwiftUI interface.
- `Packages/CleanerCore/` holds the scanner, the list of cleanable locations and the only code that deletes anything (`Remover.swift`). `Uninstaller.swift` finds apps and their files and only moves things to the Trash.
- `docs/design/prototype.html` is the approved design.

## Commands

- Create the Xcode project: `xcodegen generate` (install with `brew install xcodegen`)
- Test: `cd Packages/CleanerCore && swift test`
- Build the DMG: `Tools/package.sh` (needs Xcode, XcodeGen and a Developer ID certificate)
- Read-only scan from the command line: `swift run -c release scancheck ~ --list` (add `--apps` to see what the uninstaller would match)
- Test tour against a throwaway folder: build with `SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEMO`, then set `CLEANER_HOME` and `CLEANER_SHOTS`.

## Safety rules

- Safe items are rebuildable caches, build data and logs. Auto Clean touches nothing else and skips apps that are open.
- Every path is checked again at the moment it is deleted, without following links.
- Temporary items are offered only when nothing inside was touched for a day and no program has them open.
- Large files, your own folders and apps only ever go to the Trash, with Undo.
- The map never offers to move your Library, hidden items, main folders such as Documents, iCloud items or anything outside your home folder.
- Uninstalling keeps settings and data unless you choose otherwise. Files matched by name alone are never ticked for you.
- Apple apps, apps with background services, data another copy still uses, and storage shared between apps are left alone.
- Docker storage is never removed.
