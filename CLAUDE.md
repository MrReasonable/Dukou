# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Dukou (渡口) is a native macOS 14+ menu bar app that receives WeChat's merged-forward exports (a ZIP of messages and media) through the system Share menu and delivers them to a shelf, the clipboard, or another app's input box. It can also drive WeChat itself through Accessibility to select and export messages ("quick forward").

## Commands

Tasks are defined in `mise.toml`; each is a thin wrapper, so read the `run` line there if mise is not installed.

```bash
mise run build           # debug build of all targets (passes the real SDK version to the linker)
mise run test            # swift test
mise run run             # build, then run .build/debug/Dukou (no bundle: fallback app group, no Share entries, no updater)
mise run i18n            # localization check; run from the repo root
mise run release-config  # plist / entitlement / share-slot / Sparkle consistency; needs no secrets
mise run bundle          # assemble and sign dist/Dukou.app
mise run reinstall       # bundle + install to ~/Applications
mise run verify          # build, test, i18n, release-config, bundle

swift test --filter DukouCoreTests.InboxReaderTests            # one test class
swift test --filter DukouCoreTests.InboxReaderTests/testName   # one test
```

- **Full Xcode is required**, selected with `xcode-select`. With only the Command Line Tools, `swift test` fails with `unable to resolve module dependency: 'XCTest'` and the app fails with `plugin for module 'SwiftUIMacros' not found`. Those are toolchain errors, not code errors.
- There is no linter and no CI test job. The only workflow deploys `site/` to GitHub Pages, so run `mise run verify` locally.
- `Tests/MomentsClipboardTests.swift` and `Tests/QuickForwardFolderDeliveryTests.swift` cover `DukouApp` code and are **not** in any SwiftPM target, so `swift test` skips them. Each has its `swiftc` command in its header comment. Those commands use the older SwiftPM layout. With Swift 6.4's default build system, after `mise run build`, replace `-I .build/debug/Modules` with `-I .build/debug`, and `.build/debug/DukouCore.build/<Name>.swift.o` with `.build/out/Intermediates.noindex/Dukou.build/Debug/DukouCore-t.build/Objects-normal/arm64/<Name>.o`.
- Share extensions only register from an installed app. To test one, use `mise run reinstall`, not `dist/` or `mise run run`.
- `make-app.sh` picks a Developer ID or Apple Development identity if there is one. With an ad-hoc signature, macOS asks for the Accessibility permission again after every rebuild; `Scripts/make-signing-identity.sh` explains how to make a stable self-signed one.

## Architecture

### Targets

- **DukouCore**: Foundation-level logic shared by the app and the extension, and the only target covered by `swift test`. Compiled with `-application-extension` and Swift 6 mode. Put testable logic here, including the pure parts of the WeChat automation.
- **DukouShare**: the share extension. It has no `main`; the linker enters at `_NSExtensionMain`.
- **DukouApp**: the unsandboxed menu bar app (AppKit lifecycle with SwiftUI views, Swift 5 mode). The only target that links Sparkle.
- **DukouShareTargetsHost**: a placeholder executable for generated Share entries; never meant to be launched.

SwiftPM cannot produce an `.appex`, so `Scripts/make-app.sh` assembles and signs the bundle by hand.

### Share flow

1. The extension copies attachments into `Inbox/Staging/<id>.partial`, writes `manifest.json` and, for forwards, `intent.json`, then publishes the batch with one rename into `Inbox/Ready/`. A partly imported share is discarded, never published.
2. It writes the clipboard itself (for everything but the shelf), posts a payload-free `InboxSignal`, launches the app and exits. It shows no UI; failures are left in the inbox for the app to report.
3. `InboxWatcher` triggers a rescan from the notification, a directory watch, or wake/activate. The directory is the source of truth: `AppModel.reload()` always re-reads `Ready` instead of keeping its own state.
4. `ActionRunner` carries out the intent: activate the target app and press ⌘V via `AutoPaste`. Intents are one-shot and expire after 90 seconds, so an old request never pastes into whatever is open.

Rules that span files:

- **File ownership:** the extension writes `manifest.json`; the app keeps its own notes in `state.json` (`BatchState`: shelf contents, outcome, target, chat name).
- **Clipboard serialization:** share forwards and both quick-forward features go through `ActionRunner`'s single queue (`enqueueExclusive`). Bypassing it lets one forward paste another's files.
- **Failure handling:** a failed forward leaves its files on the clipboard and offers the shelf as a button. Only 暂存到渡口 may open the shelf by itself. Success is silent.

### Share-menu entries

- **Built-in** (shelf, clipboard): one `.appex` each from the same binary, told apart by `DKShareAction` in Info.plist. Adding one means a `ShareAction` case, a row in `Scripts/share-slots.sh`, and strings in `Resources/ShareLocalizations/<Slot>/`.
- **Per-app** (发给 Codex, Claude, or any app the user adds): generated on the user's Mac by `DirectShareEntries`, which copies the template in `Contents/Helpers` into a small app carrying the target's icon and signs it ad hoc. Ad-hoc code has no team and cannot use the app group, so these write to `~/Library/Application Support/Dukou/Relay`, and `Inbox.drain(into:)` validates each batch and moves it across. Bump `generatorVersion` when the generated bundle changes shape.
- `ShareAction.codex` and `.claude` remain only so batches from older builds still decode.

### WeChat automation

- `Sources/DukouApp/WeChat/` holds the drivers. `WeChatQuickForward` and `MomentsQuickForward` are the UI-facing controllers; `WeChatAccessibility` and `MomentsAccessibility` do the Accessibility work. The scrolling, viewport-tracking, resume, archive-parsing, HTML and Markdown logic is in `DukouCore/WeChat*.swift` and `Moments*.swift`, with tests.
- WeChat exports at most 100 messages at a time, so longer runs are batched and can be merged or resumed.
- `WeChatNativeArchive` fails closed on ZIPs it does not understand, but `unreadableArchive` only means the reader declined. Code that just passes the ZIP along must not stop for it; only `invalidTranscript` (empty or cut short) is a bad export.
- Some WeChat accounts expose no controls to Accessibility at all. `WeChatInterfaceVisibility` detects this; it is a known issue on WeChat's side, not a permission problem.

### Product constraints

From the README; do not break these: never read WeChat's database, decrypt, inject into or modify WeChat; no private APIs; no network use except Sparkle updates; extensions stay sandboxed with no network entitlement. The app must stay **unsandboxed**, because `pluginkit` refuses sandboxed callers and the 入口 switches would stop working.

## Localization

Source strings are Simplified Chinese and double as the lookup keys. Use `L10n.text("…")` / `L10n.format("…", …)`, and add every key to both `zh-Hans` and `en` in `Resources/Localizations`. `mise run i18n` fails on missing keys, unused keys, and format specifiers that differ between languages. It finds keys by regex, so pass literals without interpolation. `Bundle.module` is not used: it does not survive into the assembled `.app`.

## Values that must stay in sync

`mise run release-config` checks these:

- The app group ID in both Info.plists, both entitlements files and `AppGroup.fallbackIdentifier`. A mismatch makes shares vanish with no error.
- `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist` and `Resources/Share-Info.plist`.
- The Sparkle version, pinned exactly in `Package.swift` and in the check script.

## Releasing

1. "Release x.y.z" commit: bump version and build number in both Info.plists, and add `Resources/ReleaseNotes/<version>.md` and `<version>.zh.md` (format described in `Scripts/release-notes.swift`) plus `site/Dukou-<version>.md`. Tag it `v<version>`.
2. `mise run release` needs a clean tree, the tag on HEAD, a Developer ID identity and a notarytool keychain profile. `mise run release-dry-run` builds the DMG without the tag, clean-tree and notarization requirements.
3. Create the GitHub Release with the DMG.
4. "Publish x.y.z update feed" commit: copy `appcast.xml`, `Dukou-<version>*.html` and `updates.html` from `dist/updates/` to `site/`. Pushing `site/**` to `main` deploys the live update feed.
5. `mise run update-tap` updates the Homebrew cask; it needs the published release.
