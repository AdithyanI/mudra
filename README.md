<p align="center">
  <img src="Resources/AppIcon-1024.png" width="128" alt="Mudra app icon">
</p>

# Mudra

A macOS menu bar app that watches your camera for hand gestures and turns each one into an action you choose: open a URL, run a command, or press a key.

It was built for hands-free dictation: raise an open palm to start recording, make a second sign to send, and never touch the keyboard. Each hand can do something different, so the other hand is free for anything else, such as opening a tab or switching between them.

**Download: [mudra.adithyan.io](https://mudra.adithyan.io)** · free, for macOS 14.4 or later

<p align="center">
  <a href="https://www.youtube.com/watch?v=KtW5u9Udv0g"><img src="https://img.youtube.com/vi/KtW5u9Udv0g/maxresdefault.jpg" width="600" alt="Watch the demo on YouTube (2:23)"></a>
  <br><a href="https://www.youtube.com/watch?v=KtW5u9Udv0g">Watch the demo (2:23)</a>
</p>

<p align="center">
  <img src="docs/images/first-run.png" width="400" alt="The first run asks you to try three gestures">
  <img src="docs/images/settings.png" width="400" alt="Settings: each gesture has a switch and an action for each hand">
</p>

## Gestures

| Gesture | How |
|---|---|
| Open Palm | All five fingers up and spread, palm to the camera |
| Peace Sign | Index and middle finger up in a V, the others folded, palm to the camera |
| Thumbs Up | A fist with the thumb pointing straight up |
| Horns | Index and little finger up, the middle two folded, palm to the camera |
| Thumbs Down | A fist with the thumb pointing straight down |
| Little Finger | Little finger straight up, the other three folded, palm to the camera |
| Index Finger | Index finger straight up, the other three folded, palm to the camera |

Hold a gesture still for a moment to set it off (0.2 seconds unless you change it). The same gesture runs again once you have let it go for a moment, by lowering the hand or folding the fingers; a different gesture runs straight away. An open palm counts only with the palm towards the camera, so a hand raised in passing does not set it off. After 30 minutes with no hand in view and no typing or mouse movement, the camera switches off until you touch the Mac again.

Every gesture starts switched off. Each has its own switch and action in Settings, and can do something different for your left and right hand. Practice mode names every gesture it sees, and which hand, without running anything.

## Privacy

Frames are analysed in memory on your Mac with Apple's Vision framework. They are never stored and never sent anywhere. The only connection Mudra makes is a daily fetch of its newest version number from mudra-updates.adithyan.io, so it can offer to update itself; there is a switch for it in Settings. The camera light is on while Mudra watches, and it stops watching when you pause it or the screen is off or locked.

The code is here so that you can check all of that. The one exception is the eval build described under Hacking on it, which you can only get by building it yourself; the download never contains it.

## How much it uses

These are rough first numbers, not a proper benchmark. I will keep updating them as I measure more.

On an M4 Mac mini (10 cores) with a USB webcam, Activity Monitor shows Mudra 0.5.17 using:

| | Of one core | Of the whole CPU |
|---|---|---|
| Watching, no hand in view | about 7% | about 0.7% |
| A hand up | 15 to 18% | about 1.5 to 1.8% |

Memory is between about 60 and 200 MB.

Back of the envelope, that is about half a watt for Mudra and about 2 watts for the webcam (both estimated, not measured). Running it through an 8-hour working day comes to about 7 kWh a year, or about €3 a year at German electricity prices of about €0.40 per kWh. Most of that is the webcam, not the app.

Not measured yet: battery drain on a laptop, older and Intel Macs, and the built-in camera. If you measure it on your Mac, please open an issue with the numbers.

## Updates and feedback

Mudra offers a new version when there is one and installs it itself; an update is accepted only if it is signed by the same developer and notarized by Apple. "Send Feedback", in the menu and in Settings, drafts a mail in your own mail app with a few details about your setup that you can read and delete before sending. Bugs and ideas are also welcome as issues here.

## Uninstalling

Quit Mudra and drag it to the Trash. It leaves its settings in `~/Library/Application Support/Mudra` and its log in `~/Library/Logs/Mudra`; delete those two folders. To remove its entries from System Settings, run `tccutil reset Camera io.adithyan.mudra` and `tccutil reset Accessibility io.adithyan.mudra`.

## Requirements

- macOS 14.4 or later, on Apple silicon or Intel
- Camera access
- Accessibility access, only if you use the Press Key action

## Building

```bash
scripts/build-app.sh      # builds build/Mudra.app
open build/Mudra.app
```

It needs Xcode and nothing else. The command line tools alone are not enough, because SwiftUI's macros come with Xcode. Apple frameworks only (AVFoundation, Vision, AppKit, SwiftUI, ServiceManagement, CryptoKit, Security), no third-party dependencies.

Without signing set up, the build is ad hoc signed and macOS asks for its permissions again after each build. To sign with your own Developer ID, copy `release.env.example` to `release.local.env` and fill it in. `scripts/release.sh` then builds a notarized DMG. A copy you sign yourself only updates itself from your own releases: change the address in `Sources/Mudra/Updater.swift`, or switch the check off.

## Hacking on it

The app is under three thousand lines of Swift in `Sources/Mudra`. A new gesture is a case in `Pose`, a rule in `HandReader` (both in `Gesture.swift`) and a default in `Settings.swift`.

### The eval build

Recognition is tuned against recordings of real hands, not by feel. `scripts/install-app.sh --eval` builds and installs an eval version of Mudra for that: the same app plus a recorder. The recorder is compiled in only with that flag, the eval build is never released, and the download cannot record. `scripts/install-app.sh` without the flag puts the normal app back.

What the eval build saves, to a folder on the Mac and nowhere else:

- For every frame it analyses, the hand points Vision found and what the rules made of them, every gesture that fired and whether it ran, in one `.jsonl` file per launch. Beside those, what tells a later cleanup whether anyone was there: the seconds since the keyboard or mouse was last touched (never which key), and when the camera rested or the screen slept. Never what a gesture is set to do.
- Video of everything the camera sees while Mudra is watching, in one-minute clips, a folder for each day. Nothing is ever removed, so it wants a disk with room: two to three gigabytes for each hour. A switch keeps only the video around a hand, a fire or a mark instead.

Its section in Settings has the switches for recording and for what video to keep, and the folder (`~/Library/Application Support/Mudra/eval` unless changed). Recording is on by default in that build. It sends nothing anywhere, and it switches off the update check so that an update cannot replace it with the normal app.

Its Eval menu runs guided sample sessions, which ask for each gesture in turn, and lets you mark a gesture that should have fired (F16) or should not have (F17); the keys work from any app once Mudra has the Accessibility permission, and otherwise only from its menu. `scripts/eval.sh` replays the recordings through the rules as they are now and scores what fires against what was asked for and marked. The file format is described at the top of `Sources/Mudra/Recorder.swift`.

[AGENTS.md](AGENTS.md) is the map for coding agents, and reads well for people too: which file owns what, how to build and check, how to look at the windows without a screen, and the rules the app keeps (Apple frameworks only, nothing leaves the Mac, every release must stay updatable).

## Licence

MIT. See [LICENSE](LICENSE).

Made by [Adithyan](https://adithyan.io) in Berlin. I build tools like this in the open: follow along on [X](https://x.com/adithyan_ai) or [LinkedIn](https://www.linkedin.com/in/adithyan-ai/). Next up is [Backspace](https://backspace.video), a Mac video editor you edit through the transcript; the beta waitlist is open.
