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

- [x] Eval build on the Mac mini (the everyday Mac), recording to a folder on the 8 TB disk, set in its Settings (2026-12-17). The MacBook is back on the normal app.
- [ ] Adi: a thumbs sample session on the Mac mini (Eval menu), and marks through the day: F16 for "should have fired", F17 for "should not have", from any app (added 2026-12-17; both keys seen working on the Mac mini at 11:16, and those two test marks renamed `test` in the file).
- [ ] The first two marks (2026-12-17, 11:06 and 11:08) are both "wrong" after a peace sign fired for the left hand, 7 and 5 seconds earlier, each from about 20 frames read as peace. Look at those clips first.
- [ ] Adi to decide: encrypting the recordings volume.
- [ ] Measure the eval build's power with `powermetrics` while watching, video on and off, and check one real clip by eye. `powermetrics` needs Adi's password. Rough stand-in from `ps` on the Mac mini, a hand in view much of the time: 12% of a core filming analysed frames only, 17.5% filming every frame.
- [ ] Look into the camera's delay: frames reach the app a median 103 ms after the StreamCam took them (`t` minus `c`), more than Vision's 13 ms and half the 0.2 s hold. It is part of why a gesture does not feel instant.
- [ ] Adi to feel on the Mac mini: a different sign now fires straight after the first without lowering the hand (hold rule changed 2026-12-17, see Evidence). The same sign twice still needs the hand to drop.
- [ ] Thumbs, from the first day's numbers: of 88 fist-like stretches that fired nothing, 51 failed the thumb's clearance (and by a lot: the tip a median 0.19 palm below the highest joint, usually the index's middle joint), 15 had the thumb nearer horizontal, 14 had thumb joints Vision was unsure of. Thumbs down was never read once. No label says which of those were attempts, so nothing is changed yet: a thumbs sample session is what decides it.
- [ ] Open, from the same replay: a hold of 0.2 s takes five frames, not four, because four frames at 15 a second span 0.198 s. Letting four count fires 66 ms sooner and brought back two thumbs up, but also a peace sign read for four frames while a hand closed from a palm to a fist. Needs labels before it is changed.

## Remaining Work

**Recorder, for long-term storage**
- Done 2026-12-17: no size cap; every camera frame filmed and every clip kept (both can be switched off in its Settings); 6 Mbit/s with a key frame a second; format 3, described at the top of `Recorder.swift`, with the build's commit, macOS, Mac and Vision revision on each file's first line; per frame the capture time, Vision's time, seconds since keyboard or mouse, Vision's confidence in the hand and the rules' own verdict; what became of each fire; a mark names the fire before it.
- Left out on purpose, from the three reviews of 2026-12-17:
  - A larger camera mode or more than two hands: they would change what the app itself sees, and the eval build has to see what the released app sees.
  - Body pose, to tie a hand to a person and check left and right: a second Vision request on every frame. Measure power first.
  - Marks by pose and hand from the menu, and sample-session cues for gestures that do not exist yet: worth doing when the first labels turn out too thin.
  - The recorder is called synchronously from the camera queue, so a stalling disk would stall recognition too. Not seen; the encoder dropped no frame in 145 clips.
  - `t` stops while the Mac sleeps (clip lines carry a true `wall`); the frames of a file changed mid-clip when the folder is changed are not followed.

- From the second round of reviews, 2026-12-17: clips are a minute long and HEVC, in a folder for each day; the recorder checks free space in a way that works off APFS too, retries a failed open once a minute, mends a torn last line, waits for closing clips at quit, repeats `state` and `screen` after a gap and writes a `record` line when recording is switched. Not done: the recorder still runs in step with the camera queue, and the StreamCam's own cost (about 7% of a core in the camera and decoder processes, more than recording's 2.5%) is not looked into.

**Annotation and cleanup, separate from the app**
- To decide before any labelling by a model outside the Mac (Claude or Gemini): it would mean frames leaving the Mac, which the rule below and `AGENTS.md` forbid as they stand. Either the rule gets an exception Adi words, or labelling is done by something that runs on the Mac.
- Claude is to be the annotator and cleaner (Adi, 2026-12-17); how and how often is decided later. What it will have beyond the pictures: `state` lines (watching, resting, paused), `screen` asleep and awake, and per frame the hands found and the seconds since keyboard or mouse. Whether a person is in an otherwise handless clip can be worked out later from the video itself, on the Mac mini, so nothing is stored for it.
- The cleaner never edits a recording. Its labels and what it removed go in files of its own beside them; the one exception so far is a test mark renamed `test` in place.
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
- No storage cap: the disk has 8 TB, and pruning is a later, separate decision (Adi, 2026-12-17). The recorder stops filming under 10 GB free.
- Collect everything, since storage is not the limit (Adi, 2026-12-17: "anything that you want to collect, you can collect"): all video is kept, hands or not. About 2 to 2.7 GB for each hour of watching; the 7.2 TiB free is more than a year at ten hours a day.

## Evidence and Progress

- 2026-12-16: eval build on `main`, installed on the MacBook as 0.5.18-eval and signed with the Developer ID. The normal build was searched and holds none of the recorder's strings; `scripts/check-full.sh` passed; `scripts/eval.sh` ran over two recordings with no frames yet, as watching was paused on that Mac. Recording with a real hand is still unproven.
- 2026-12-17: recorder rewritten for long-term storage. Driven with 150 s of made-up frames (a hand at 50 s, a mark at 100 s): the eight ten-second clips within thirty seconds before each were kept with their `clip` lines and the other seven deleted; 600 frame lines; clips play as 960×540 H.264. Installed on the MacBook, where watching is paused, so still no real frames.
- 2026-12-17: on the Mac mini with real hands (Logitech StreamCam, 960×540): frame lines, fires and ten-second clips at 6 Mbit/s arrive on the 8 TB disk, and the replay over 1,485 frames gives the same eight fires as live. The replay had been skipping frame lines whose keys did not start with `k` (two in three); fixed, and the recorder now writes its keys sorted. Power still unmeasured.
- 2026-12-17, hold rule: two faults found by replaying the first hour (59 minutes, 50 fires) through a port of the rules. A hold could complete across a gap longer than the tolerance, from two frames of the pose; and after a fire, any enabled pose in view kept the rule from re-arming, so a different sign shown next was swallowed (4 times that hour, re-armed only after 2 to 5.7 s). Now a gap breaks a hold, and only the sign that fired is spent until the hand drops. Replay of the same hour with the new rule: the 4 swallowed signs fire, one open palm that had fired through the gap fault no longer does, and nothing else changes. The two fires marked wrong (peace, left hand) still fire: in both the hand had just been on the keyboard or mouse, and it is two cases, so no rule yet.
- 2026-12-17, later: three reviews (code audit for loss, what a model will want, the live recordings). Live: 145 finished clips matched their frame lines frame for frame and the keep rule behaved as written. Fixed from them: a write error would have crashed the app and never reopened the file; a restart by script cut the last clip short (now closed on SIGTERM: last clip 5.94 s for frames up to 5.81 s, no stray file); settings changed while recording was off never reached the file. Format 3 verified on the Mac mini: 151 video frames in a ten-second clip, every frame line in the video, replay still gives the live fires.
