# Minimal Launcher

A minimal, privacy-first macOS launcher for apps, folders, Google searches and local text clipboard history. Requires macOS 26.5 or later. No third-party runtime or network entitlement.

<p align="center">
  <img src="Resources/launcher.png" width="640" alt="Minimal Launcher showing commands and macOS apps, with Calendar selected">
</p>

## Install from GitHub Releases

For Apple silicon Macs running macOS 26.5 or later, download `Minimal-Launcher-arm64.dmg` and its `.sha256` file from [Releases](https://github.com/pHo9UBenaA/minimal-launcher/releases). In the download directory, verify the checksum:

```sh
shasum -a 256 -c Minimal-Launcher-arm64.dmg.sha256
```

After an `OK` result, quit any running copy, open the DMG, drag **Minimal Launcher** into **Applications**, and eject the image. Launch the app from Applications. Look for the ⌘ menu bar icon, then press ⌘ Space.

These personal builds are ad-hoc signed, not Developer ID signed or notarized. Gatekeeper may block downloaded builds. If so, build from reviewed source using the instructions below. The checksum checks file integrity, not publisher identity. Release builds omit the optional Chrome automation entitlement.

### Upgrading from Command Palette

Quit the old app before opening Minimal Launcher so the global shortcut is available. The new bundle ID uses a separate sandbox and Keychain service. Settings, folder bookmarks and clipboard history are not migrated or deleted. Select your folders again and enable clipboard capture only if desired. To erase old history, use **Clear History** in the old app before removing it.

## Build and open

Use Swift 6.2 or later with the macOS 26.5 SDK or newer. On standalone Command Line Tools without the SwiftUI State macro, the scripts prefer the installed 26.5 SDK unless you set `SDKROOT`. From the repository root, choose a code signing identity and reuse it across updates:

```sh
security find-identity -v -p codesigning
export SIGN_IDENTITY='Your code signing identity'
Scripts/package
open '.build/Minimal Launcher.app'
```

The build verifies App Sandbox, Hardened Runtime and the exact permissions of the selected variant. If no identity is available, use `SIGN_IDENTITY=- Scripts/package` for an explicit ad-hoc build. GitHub Releases use this option. Switching identities or updating an ad-hoc build may require renewed access to the container or Keychain. Quit the previous copy but keep it available until you verify access to existing history. Use the app bundle, not `swift run`, to test permissions.

## Use

| Shortcut | Action |
| --- | --- |
| ⌘ Space | Show or hide the launcher (default) |
| / | Focus the search field, or type `/` if already focused |
| ↑ / ↓ | Select the previous or next result |
| Ctrl P / Ctrl N | Select the previous or next result while typing |
| Return | Open the selected item or copy a history entry |
| ⌘ K | Toggle actions |
| ⌘ , | Open Settings |
| ⌘ Delete | Delete the selected history entry |
| Esc | Close actions, go back or hide the launcher |

Saved shortcuts take precedence. If Spotlight uses ⌘ Space, change its shortcut in **System Settings → Keyboard → Keyboard Shortcuts → Spotlight**, or choose another shortcut in the launcher's **⌘ → Settings → Global shortcut**.

To start at login, turn on **⌘ → Settings → General → Launch at Login**. If macOS requires approval, click **Open Login Items…** and allow Minimal Launcher.

- **Applications:** search by app name or localized display name. Exact matches come first, followed by apps opened through Minimal Launcher, most recent first. Other matches keep their usual order. Minimal Launcher stores only the latest successful launch time per app in local preferences, keyed by bundle ID or, if unavailable, app path. New apps appear automatically on your next search after indexing finishes. If an app is missing or you moved folders, choose **Settings → Local search → Refresh Index**.
- **Directories:** select **Add Search Folder** in Settings. Only selected trees are indexed, using read-only bookmarks. Pick Finder or Zed as the opener. Removing a root drops it from the index; disabling search retains the selection.
- **Web:** type a query, select the Google action and press Return. Only Chrome is registered. The app does not send queries while typing.
- **Clipboard:** enable **Record copied text**, then copy text and open **Clipboard History**. Return copies an entry; paste manually with ⌘ V. If access is set to Ask or Deny, monitoring pauses. Use macOS System Settings to change the policy.

Clipboard history is off by default. The app encrypts copied text with AES-GCM before storing it in a local SQLite database. The Keychain item `clipboard-history-v1` under `io.github.pho9ubenaa.minimal-launcher` holds the encryption key, not the text. The key does not sync via iCloud. Timestamps remain readable. The default lifetime is 24 hours. Disabling capture hides history but preserves stored entries until expiration. Use **Clear History** to delete them immediately. Some secrets are not marked confidential and may be recorded.

### Optional Chrome automation

The standard build cannot automate Chrome. The following build adds a Chrome-specific Apple Events sandbox exception. **Automation consent allows more than opening a private window.** Use this experimental variant only if you accept that permission:

```sh
CHROME_AUTOMATION=1 Scripts/package
open '.build/Minimal Launcher.app'
```

Enable **Private window action** in Settings. Test with a non-sensitive query first, both when Chrome is closed and when it is already open. Verify that Chrome opens an Incognito window. If permission is denied or private mode is unavailable, the action must not retry as a regular search. Rebuild without the flag to remove the capability. Feature switches do not revoke macOS permissions.

## CI and releases

Pull requests run release tests and build a verified DMG on a macOS runner. Download the `macOS-arm64` artifact from the workflow run for seven days. Only successful pushes to `main` publish GitHub Releases. Tags use `v<CFBundleShortVersionString>-build.<run number>`; change the marketing version in `Resources/Info.plist`. Release visibility follows repository visibility.

Build the installer locally with `Scripts/dmg` using the same `SIGN_IDENTITY` setting. The disk image and checksum are in `.build/dist/`. Before committing workflow changes, run `Scripts/lint-actions.sh` with `ghalint`, `zizmor`, `actionlint`, `shellcheck` and an authenticated `gh` CLI or GitHub token.

## Development

```sh
Scripts/test
Scripts/test -c release --enable-code-coverage
swiftc -O Sources/LauncherCore/Search.swift Benchmarks/SearchBenchmark.swift -o .build/search-benchmark
.build/search-benchmark
```

`Scripts/test` resolves Swift Testing framework paths for standalone Command Line Tools. Tests use synthetic data, a unique pasteboard, temporary databases and injected keys. The benchmark measures ranking over 20,000 synthetic names, not panel presentation time.

### Mutation testing

Install [Muter 17](https://github.com/muter-mutation-testing/muter/releases/tag/17) on `PATH` or place its executable at `.build/tools/muter`. Run the retention check from the repository root:

```sh
PATH="$PWD/.build/tools:$PATH" muter run --skip-update-check --skip-coverage \
  --files-to-mutate Sources/LauncherCore/ClipboardHistory/ClipboardRetention.swift
```

Expect `RelationalOperatorReplacement` to report `mutant killed (test failure)`. A build error does not count as a detected mutation.
