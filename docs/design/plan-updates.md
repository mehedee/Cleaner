# In-app updates (2.1.0)

Status: approved 2026-12-25, with a check at every start added. Risk: high, because an updater downloads code and replaces the app.

## What you get

- "Check for Updates…" in the Cleaner menu.
- An Updates section in Settings: installed version, last check, a check when Cleaner opens, a daily check, and "Check now". Both checks can be turned off.
- One check at every start and one a day while Cleaner stays open. It shows the release notes and asks before it installs anything.
- Settings, scan history and Full Disk Access are kept: the app keeps its bundle id, signer and place.

## How

Use Sparkle 2.11.1, pinned to that exact version. Myra already updates this way, on 2.10.0; 2.11.1 has security fixes.

| Option | For | Against |
|---|---|---|
| **Sparkle (pick)** | Checks signatures, replaces the app safely, can recover, already used in Myra | First outside dependency in Cleaner |
| Own updater | No dependency | We would own signature checks and app replacement, the riskiest part |
| Only show "2.1 is out" with a link | Smallest | You still download and drag the app yourself |

## Safety rules

- The list of versions and the disk image are both signed with a new Cleaner key. A missing or wrong signature means no install.
- The private key stays in the login Keychain as `com.mehedee.cleaner`. It is never written to the repository. The app holds only the public half.
- The disk image stays signed by WorkersLab LLC and notarized.
- No silent installs, no system profile sent, no package installers, no patch files (full downloads only).
- An update never restarts Cleaner in the middle of a clean-up or uninstall. It waits until the work has stopped safely.
- Each check contacts GitHub, which sees the IP address as with any download. The README will say so. It is the first time Cleaner uses the network.

## Changes

1. `project.yml`: add Sparkle, the update settings and version 2.1.0 (7).
2. `App/Support/Updater.swift` (new): starts Sparkle once, reports its state. Off in demo builds.
3. `CleanerApp.swift`, `SettingsView.swift`: menu item and section.
4. `Tools/package.sh`: sign Sparkle's helpers before the app, then make and verify the signed `appcast.xml`. Stop if the Keychain key does not match the app.
5. `README.md`: how updates work, the network note, release steps.

The feed is `https://github.com/mehedee/Cleaner/releases/latest/download/appcast.xml`, attached to each release. The Made by Ghost page keeps working, since it picks the `.dmg`.

## Tests, on throwaway copies

- Old to new update installs, restarts, and keeps settings.
- Refused: changed disk image, changed version list, wrong key, older version.
- Offline, cancelled download, and "you're up to date" give a clear message.
- Update asked for during a clean-up and during an uninstall: nothing is cut off.
- Existing 73 core tests, the app tour, Gatekeeper and notarization.

## Limits

- 2.0.0 has no updater, so 2.1.0 must be installed by hand once. I would do that on this Mac.
- If the private key is lost, one more hand install is needed. Back up the Keychain item.

## Rollback

Delete `appcast.xml` from the release and updates stop being offered. Going back to 2.0.0 is a hand install from its disk image; saved data is not changed.
