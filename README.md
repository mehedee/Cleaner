# Cleaner

A native Mac app that finds reclaimable disk space and cleans it, automatically or item by item. Requires macOS 14 or later.

## Install

1. Download the DMG from the latest release, open it and drag Cleaner to Applications.
2. The app is signed but not yet notarized by Apple, so macOS blocks it the first time. Open System Settings, then Privacy & Security, and choose Open Anyway.
3. For a complete scan, turn on Full Disk Access: System Settings, Privacy & Security, Full Disk Access, then switch on Cleaner and reopen it.

## Code

- `App/` is the SwiftUI interface.
- `Packages/CleanerCore/` holds the scanner, the list of cleanable locations and the only code that deletes anything (`Remover.swift`).
- `docs/design/prototype.html` is the approved design.

## Commands

- Create the Xcode project: `xcodegen generate` (install with `brew install xcodegen`)
- Test: `cd Packages/CleanerCore && swift test`
- Build the DMG: `Tools/package.sh` (needs Xcode, XcodeGen and a Developer ID certificate)
- Read-only scan from the command line: `swift run -c release scancheck ~ --list`
- Test tour against a throwaway folder: build with `SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEMO`, then set `CLEANER_HOME` and `CLEANER_SHOTS`.

## Safety rules

- Safe items are rebuildable caches, build data and logs. Auto Clean touches nothing else and skips apps that are open.
- Every path is checked again at the moment it is deleted, without following links.
- Large files only ever go to the Trash.
- Docker storage is never removed.
