# Recognition data and tuning

## Goal and Scope

Make gestures fire reliably in everyday use, and prove it against recordings of real use rather than by feel. The known problems, as Adi reports them:

- Thumbs up and thumbs down often do not fire, even when shown from scratch.
- Showing a gesture again shortly after it fired does not fire.
- Going straight from one sign to another (an open palm, then something else) does not fire the second.
- Now and then something fires that should not have.

Alongside, build up a long-lived, labelled store of what the camera saw, so recognition can later be learned instead of hand-tuned. Store raw data generously now, and decide later which gestures to keep and what to train.

Out of scope for now: training or shipping any model (Adi, 2026-12-17: "we do not have to worry too much about the model"), and any release (0.5.18 stays the published version until Adi asks).

## Done When

- [ ] The eval build records on the Mac that is used all day, to its external disk, with nothing deleted and the frames before a missed gesture kept.
- [ ] The recording format is written down and stable enough for a separate annotation and cleanup job to read without the app.
- [ ] A baseline score exists from sample sessions and everyday marks, with each miss explained (no hand found, hand found but the rule said no, wrong hand, or the hold rule).
- [ ] Changes to the rules raise that score on every kept recording, hold up with the real gesture in front of the camera, and are ready to ship when Adi asks for a release.

## Where things stand

The eval build exists and is described in `AGENTS.md` (Build and verify) and `README.md` (The eval build). In short: `scripts/install-app.sh --eval` builds Mudra with `EVAL`, which adds a recorder (`Sources/Mudra/Recorder.swift`), an Eval menu with guided sample sessions and should/should-not-have-fired marks, and an Eval section in Settings (recording on by default, clips on or off, a size cap, the folder). `scripts/eval.sh` replays recordings through the current rules (`Judge` in `Sources/Mudra/Gesture.swift`, shared with the live path) and scores them. The normal and released app contain none of it.

## Current Work

- [x] Eval build on the Mac mini (the everyday Mac), recording to `/Volumes/DobbyData/Mudra/eval` on the 8 TB disk (2026-12-17). The MacBook is back on the normal app.
- [ ] Adi: a thumbs sample session on the Mac mini (Eval menu), and marks through the day.
- [ ] Adi to decide: the 8 TB volume is not encrypted, and the clips show a face and a room. APFS can encrypt it in place; it needs a passphrase kept somewhere.
- [ ] Measure the eval build's power with `powermetrics` while watching, video on and off (it now encodes every analysed frame, four a second with no hand in view), and check one real kept clip by eye. `powermetrics` needs Adi's password.
- [ ] From the first thumbs session: the two things Adi notices most (2026-12-17) are thumbs, and a second sign straight after the first being slow.

## Remaining Work

**Recorder, for long-term storage**
- Done 2026-12-17: no size cap, the thirty seconds before a hand, fire, mark or cue kept, 6 Mbit/s video, a frame line for every analysed frame, format 2 described at the top of `Recorder.swift`.
- Open: video is only the analysed frames, so a gesture whose hand Vision never found is filmed at four frames a second. Filming every camera frame (15 a second) would serve an image model better; decide after the power measurement.
- Open: a clip left undecided by a crash stays in the folder with no `clip` line. The later cleanup job can treat a `.mov` no line names as one to delete.

**Annotation and cleanup, separate from the app**
- Adi runs a scheduled cleanup job over the recordings, starting with the moments around fires and marks. A vision model (Gemini) can label clips: which gesture, which hand, or none. That job reads the store; it does not live in Mudra.
- Labels in order of worth: marks and sample-session cues (ground truth), then model labels, then the rules' own fires (only the current rules' guess).

**Tuning, once there is data**
- Baseline with `scripts/eval.sh`, then explain each miss with `--frames` and the clip's stills.
- Hypotheses to check first, in `Sources/Mudra/Gesture.swift`:
  - The hold rule re-arms only after the hand leaves view for 0.6 s or shows no enabled pose for 1.5 s. That fits both the missed repeat and the missed sign after an open palm.
  - Thumbs need all four fingers read as curled, the thumb nearer vertical than horizontal, longer than 0.35 palm lengths and 0.25 clear of every other joint: strict for a loose fist or a tilted thumb.
  - A gesture set for one hand fails when Vision names the hand wrongly, which may happen more often with a fist than an open hand.

**Later, not now**
- A small classifier on Vision's hand points in place of the hand-written thresholds (Create ML's hand pose classification), trained on the labelled store.
- Later still, a small model from the image straight to gesture and hand. It needs far more data; its gain is accuracy and fit, not speed, since Vision is most of today's cost.
- Which gestures to keep, decided from the data.

## Decisions and Context

- One codebase: everything for evaluation sits behind `#if EVAL` on `main`, is never released (`scripts/release.sh` refuses an `-eval` version), and is described openly in the README. A separate private branch was tried and dropped as confusing (2026-12-16).
- Recording is local only: the recorder has no network code, the eval build switches the update check off, and recordings are never committed or copied off the Mac.
- Recording is on by default in the eval build (Adi, 2026-12-16).
- No storage cap: the disk has 8 TB, and pruning is a later, separate decision (Adi, 2026-12-17). The recorder deletes only video that had no hand, fire, mark or cue in it or in the thirty seconds after, and stops filming under 10 GB free.

## Evidence and Progress

- 2026-12-16: eval build on `main`, installed on the MacBook as 0.5.18-eval and signed with the Developer ID. The normal build was searched and holds none of the recorder's strings; `scripts/check-full.sh` passed; `scripts/eval.sh` ran over two recordings with no frames yet, as watching was paused on that Mac. Recording with a real hand is still unproven.
- 2026-12-17: recorder rewritten for long-term storage. Driven with 150 s of made-up frames (a hand at 50 s, a mark at 100 s): the eight ten-second clips within thirty seconds before each were kept with their `clip` lines and the other seven deleted; 600 frame lines; clips play as 960×540 H.264. Installed on the MacBook, where watching is paused, so still no real frames.
- 2026-12-17: on the Mac mini with real hands (Logitech StreamCam, 960×540): frame lines, fires and ten-second clips at 6 Mbit/s arrive on the 8 TB disk, and the replay over 1,485 frames gives the same eight fires as live. The replay had been skipping frame lines whose keys did not start with `k` (two in three); fixed, and the recorder now writes its keys sorted. Not yet seen live: a clip with no hand being deleted. Power still unmeasured.
