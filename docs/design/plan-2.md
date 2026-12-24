# Cleaner 2 plan

Status: approved on 25 December 2026. The look is in [preview-2.html](preview-2.html), which uses sample data.

**Goal:** show what filled the disk since last time, and find the safe storage that apps hide outside the usual cache folder.

**Not in scope:** a health score, automatic background cleaning.

## 1. Fix the three deletion and window bugs first

| Bug | Change | Proof |
|---|---|---|
| A crash during cleaning leaves a hidden `.cleaner-<UUID>` folder | Write a small journal entry (original path, temporary name, file identity) before the rename and clear it afterwards. On launch, offer **Finish cleaning** or **Show in Finder**. There is no "put back", because the folder may already be half erased. | Test: stop between rename and erase, relaunch, finish. Test: a folder with no matching journal entry is never touched. |
| The Full Disk Access menu can replace a running uninstall | Refuse in `present` while an uninstall is working, and disable the menu item while a sheet is open | Test on the state, plus a manual check |
| Undo offers a half-emptied Trash item at full size | Remove Undo for it, and show that it is incomplete with its real size | Test: stop partway, check the entry |

## 2. Hidden storage

Read-only check of one Mac on 25 December 2026:

| Place | Found | Covered today |
|---|---|---|
| Chromium-type caches in `~/Library/Application Support` | about 830 MB in 130 folders, 18 apps | No. Today's list covers 20 named apps at the top level only, and found 6 MB. |
| Offline website data, crash reports and logs in the same folders | about 400 MB | No |
| Clang module cache in the per-user system cache folder | 1.0 GB | No |
| Gradle wrapper versions and npx runs | 145 MB and 133 MB | No |
| Caches inside app containers | not measured, needs Full Disk Access | No |

### What is offered

| Level | Places |
|---|---|
| **Safe** | `Cache`, `Code Cache`, `GPUCache`, `ShaderCache`, `GrShaderCache`, `GraphiteDawnCache`, `Dawn*Cache`, `Service Worker/ScriptCache`, `component_crx_cache`, `extensions_crx_cache`, including profiles and `Partitions` |
| **Safe** | `Data/Library/Caches` in containers of non-Apple apps, the Clang `ModuleCache`, `~/.gradle/wrapper/dists`, `~/.npm/_npx`, `~/go/pkg/mod/cache/download` |
| **Review** | `Service Worker/CacheStorage` (may hold offline work), `Crashpad/completed`, app logs older than 7 days, app group container caches, Maven, NuGet and Dart package stores |
| **Never** | `IndexedDB`, `Local Storage`, `Session Storage`, `Cookies`, `HTTPStorages`, `WebKit` data, `blob_storage`, chat history, anything in Apple's containers |

### Rules for calling something safe

1. The folder name matches the list exactly. A name alone is never enough: "Cache" could be a saved game.
2. Its parent is proven to be a Chromium data folder by at least two marker files, or it is one of the fixed paths above.
3. The owning app is closed and no process has a file open inside. If that cannot be checked, the item is not offered.
4. `Remover` repeats all three checks itself just before deleting. The scan result is not trusted.
5. No link is followed, and nothing on another disk is touched. This is how it works today.

The Clang cache is a second place outside the home folder. `Remover` gets that one exact path, resolved from macOS, not the folder around it.

Tests use a fake home: a real cache, a look-alike "Cache" folder with no markers, a running app, a link in the path, a folder swapped after the scan, and every "Never" place.

## 3. What changed

- After each full scan, save sizes per category and per top-level folder in `~/Library/Application Support/Cleaner/history.json`. No file names.
- Keep 90 days. Add **Clear history** and a switch to turn it off.
- A stopped scan, or one with different access, is not compared, so Overview never reports false growth.
- An unreadable or newer-version file is ignored and does not block the app.

## 4. New layout

- Five pages plus Settings: Overview, Reclaim, Disk Map, Apps, Memory.
- Reclaim joins Clean Up, Large Files and Developer. Activity moves into Overview. Every current action keeps a place.
- "I need 20 GB" selects safe items first, then review items. It never selects your own files.
- Green means safe and orange means review, and nothing else uses them. Light themes use darker text shades of both.
- Every category, storage kind and page has one of six other colours, with a separate set for light themes. A name or symbol always stands beside the colour. The Disk Map stays neutral for now.

| Colour | Dark | Light | Clean-up categories | Storage bar | Memory bar |
|---|---|---|---|---|---|
| Blue | `6CA8FF` | `1F6FEB` | App caches, Xcode, Simulators | Applications | Apps |
| Violet | `B18CFF` | `7A4FE0` | Editors, Old editor settings, Compiler | Projects | System |
| Cyan | `4FD0E8` | `0B7F9A` | Offline data, Docker | Library | Cached files |
| Pink | `FF7EB6` | `C9307C` | Hidden inside apps | Personal files | Compressed |
| Yellow | `F2D14B` | `8A6D00` | Packages, node_modules | | |
| Slate | `9AA3B5` | `667085` | Logs, Temporary, Trash | System and other | |

- One symbol per meaning, and real app icons beside app caches.

## 5. Developer clean-up commands

Show a command to copy for tools that must clean themselves, such as `docker system prune`. Cleaner never runs them. Each says what is lost.

## 6. Themes

Every theme is glass and lets a little of the desktop through. **Onyx is the default.** Obsidian, Midnight and Porcelain are replaced.

| Theme | Look | Main button |
|---|---|---|
| **Onyx** (default) | Black glass, neutral, dark | White |
| **Graphite** | Its own grey as glass, dark | Champagne |
| **Frost** | Clear white glass | Blue |
| **Bloom** | Rose glass, light | Raspberry |
| **Cobalt** | Deep blue glass, dark | White |

- Automatic uses Frost by day and Onyx at night.
- The sidebar is the most see-through part. The page behind text is denser, so small text stays readable on any wallpaper.
- The window uses the system's behind-window blur, which works from macOS 14. Controls keep the Liquid Glass the app already uses on newer systems.
- **Reduce transparency** in System Settings makes every theme solid.
- Saved choices move over: Obsidian to Onyx, Midnight to Cobalt, Porcelain to Frost.
- Check scrolling and memory use before and after, because the window is opaque today.

## 7. App icon

The disk map with one block lifted out: white blocks on near-black, with a yellow to red lifted block (Ember, the chosen default). Built in layers for light, dark, clear and tinted, with a simpler drawing at 32 px and below. It replaces the five Dock icons, and one icon style replaces the three in Settings. Saved choices are ignored safely.

## Order

Each step is its own pull request and can be reverted alone.

1. Bug fixes
2. Hidden storage
3. Scan history
4. New layout and goal
5. Developer commands
6. Themes
7. Icon

Steps 1 and 2 change what gets deleted, so tests come first and each needs a review before merge.

## Risks

- **A wrong "safe" label loses data.** Rules 1 to 4 are the protection. New folder names start as Review until checked on a real app.
- **Apps change their folders.** An unknown layout is skipped, not guessed.
- **More places make the scan slower.** Measure before and after step 2.
