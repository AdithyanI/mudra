# Mudra

A macOS menu bar app that watches the camera for hand gestures and turns them into actions the user chooses: open a URL, run a command, or press a key. It is a free, open-source app, downloaded from mudra.adithyan.io; `README.md` is what users and contributors read.

## Routing

- Poses, their thresholds and the hold rule: `Sources/Mudra/Gesture.swift`. Camera and frame pacing: `Sources/Mudra/CameraWatcher.swift`. Saved settings and their defaults: `Sources/Mudra/Settings.swift`. How an action is carried out: `Sources/Mudra/Action.swift`. Settings window: `Sources/Mudra/SettingsView.swift`. Menu and wiring: `Sources/Mudra/AppDelegate.swift`. Update check, install and the move out of the disk image: `Sources/Mudra/Updater.swift`.
- Settings live in `~/Library/Application Support/Mudra/settings.json`, read at launch. Quit Mudra before editing it by hand; a file that does not parse is moved to `settings.broken.json`.

## Build and verify

- `scripts/build-app.sh` builds `build/Mudra.app`. `scripts/install-app.sh` builds, replaces `/Applications/Mudra.app` and starts it.
- `scripts/release.sh` builds the download: a DMG signed with the Developer ID, notarized and stapled, in `build/release/`; the disk image's window is laid out by `scripts/dmg-settings.py`, through dmgbuild run with `uvx`. Bump both version numbers in `Resources/Info.plist` first, and write the version's section in `CHANGELOG.md`: `publish.sh` puts it on the GitHub release and refuses without it. `scripts/publish.sh` then uploads it and the `latest.json` that installed copies read, and makes the GitHub release `v<version>` with the same DMG, tagged at HEAD (so commit and push first; it refuses otherwise). Publish only when Adi asks for a release; an installed copy updates only to a higher build number, signed by the same developer. The site's download link is a redirect in the website's repository and is changed there.
- Signing reads `release.local.env`, which is untracked and holds only paths to this Mac's signing material (`release.env.example` lists the names). A Mac without it builds with an ad hoc signature, and macOS then asks for the permissions again after every build; `scripts/install-app.sh` clears the stale Accessibility entry in that case.
- Proof is the real gesture in front of the camera. The app logs to `~/Library/Logs/Mudra/mudra.log`; `defaults write io.adithyan.mudra verbose -bool true` adds a line per analysed frame with a hand in it. Practice mode (menu or Settings) names every pose and hand without running an action, and logs each one. Each camera start logs the mode it chose (`camera mode`) and the size of the frames that arrive, again whenever that size changes; a camera change is checked on a MacBook's own camera and on a 16:9 webcam, which behave differently.
- Only the person at the Mac can grant the camera permission, and Accessibility for the Press Key action.
- An agent cannot capture the screen. To look at the Settings window or the first run, add a temporary block in `AppDelegate` behind an environment variable that opens the window, caches its content view to a PNG (`bitmapImageRepForCachingDisplay`, `cacheDisplay`) and exits; remove it before a release. It writes through the real settings file, so copy that aside first and put it back.
- `scripts/forget-mudra.sh --yes` makes a Mac forget Mudra (app, settings, log, both permissions) for a first-run test from scratch.
- A threshold in `HandReader` is changed from a measurement, not a guess: switch the verbose log on, hold the hand in known positions in a known order, and read what was logged. The palm-side rule for the open palm was set that way.
- The app icon is built by `scripts/make-icon.swift`: it draws the plate and places the hand from `scripts/icon-glyph.png` (white on clear; the Gyan mudra, generated and chosen in December 2026). Run `scripts/make-icon.sh` after changing either.
- `scripts/check-fast.sh` is the commit gate; `scripts/check-full.sh` also compiles.

## Rules

- Apple frameworks only (AVFoundation, Vision, AppKit, SwiftUI, ServiceManagement, CryptoKit, Security); no third-party dependencies.
- Frames are analysed in memory on the Mac and never stored or sent anywhere. The app's only network use is the update check in `Updater.swift`, which fetches and sends nothing about the person; keep it that way, it is a promise on the website and in the welcome.
- The repository is public: no secrets, machine paths or private notes in tracked files or commit messages.
- Copies already installed update themselves, so every release must keep what they check: the feed at `mudra-updates.adithyan.io/latest.json` answering 200 with `version`, `build` (a whole number, higher each time), `url` (https, same host) and `sha256`; a Developer ID signed, notarized DMG with `Mudra.app` at its root; the same bundle identifier and team; a build that still runs on macOS 14.4; and no bot protection on that hostname.
- What a gesture is set to do is private: it is never logged in full, sent, or put in the feedback mail's details.
- Apple's SF Symbols may be used inside the app but not in the app icon.
- It runs all day, so power matters: measure with `powermetrics` before and after any change to frame rate or resolution.
- A new pose is a case in `Pose`, a rule in `HandReader`, and a default in `Settings.defaultGestures`. Every pose ships switched off.
