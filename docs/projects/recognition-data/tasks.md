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

- [x] The eval build records on the Mac that is used all day, to its external disk, with nothing deleted and the frames before a missed gesture kept. (2026-12-17)
- [x] The recording format is written down and stable enough for a separate annotation and cleanup job to read without the app. (Format 3, at the top of `Sources/Mudra/Recorder.swift`.)
- [ ] A baseline score exists from sample sessions and everyday marks, with each miss explained (no hand found, hand found but the rule said no, wrong hand, or the hold rule).
- [ ] Changes to the rules raise that score on every kept recording, hold up with the real gesture in front of the camera, and are ready to ship when Adi asks for a release.

## Where things stand

Paused on 2026-12-17 at Adi's word; he comes back to it later. Collection runs by itself meanwhile.

- The eval build (`scripts/install-app.sh --eval`; see `AGENTS.md`, Build and verify, and `README.md`, The eval build) runs on the Mac mini and records everything the camera sees while Mudra is watching: hand points and the rules' verdict for every analysed frame, fires and what became of them, marks, and all video, in a folder for each day on the 8 TB disk. The MacBook runs the normal app.
- The hold rule was changed from the first hour of data: a different sign fires straight after the first, and a gap breaks a hold. It is on `main` and in the Mac mini's eval build, not in a release.
- Thumbs are measured but not changed: there are no labels yet to say which fist-like moments were attempts.
- The open palm and the peace sign now need the palm facing the camera squarely (2026-12-17, from the first day's marks; see Evidence). On `main` and in the Mac mini's eval build, not in a release.
- No sample session has been run, so `scripts/eval.sh` has no `SCORE` to compare yet; it only says whether a replay fires what fired live.
- On `main` and not yet released (0.5.18 is the published version): the hold rule above, the facing rule for the open palm and the peace sign, the little finger sign, horns needing the palm side, the signs' own pictures in place of emoji (`PoseGlyph`; the two screenshots in `docs/images` still show emoji and want retaking before a release), and the fire sound, now one short tap (Adi chose it by ear on 2026-12-17). All belong in the next version's `CHANGELOG.md` section.

## Current Work

Start here when this is picked up again.

**Waiting on Adi**
- [ ] A thumbs sample session on the Mac mini (Eval menu, 3 minutes). It is the one thing that unblocks thumbs and gives the first `SCORE`.
- [ ] Marks through the day: F16 for "should have fired", F17 for "should not have", from any app. Both keys were seen working on the Mac mini on 2026-12-17.
- [ ] A peace sign and an open palm with the left hand, shown on purpose: every left one recorded on 2026-12-17 looked like a hand at the keyboard and no longer fires, so none was known to be meant. Mark F16 if a real one is missed.
- [ ] How the new hold rule feels: one sign straight after another without lowering the hand. The same sign twice still needs the hand to drop.
- [ ] Decide: may frames leave the Mac to be labelled by a model (Claude or Gemini)? The rule in `AGENTS.md` and below says recordings are never copied off the Mac. Either Adi words an exception, or labelling stays to numbers and to what runs on the Mac.
- [ ] Decide: encrypting the recordings volume.
- [ ] His password once, for `powermetrics`: the eval build's power while watching, video on and off, is unmeasured. What is known without it: recording costs about 2.5% of a core, the StreamCam's own camera and decoder processes about 7%.

**Next for the agent, in this order**
- [ ] After the sample session: baseline with `scripts/eval.sh`, then explain each miss with `--frames`.
- [ ] Thumbs. The first day's numbers: of 88 fist-like stretches that fired nothing, 51 failed the thumb's clearance (and by a lot: the tip a median 0.19 palm below the highest joint, usually the index's middle joint, so lowering the 0.25 rescues little), 15 had the thumb nearer horizontal, 14 had thumb joints Vision was unsure of, 5 were the hand Vision named wrongly for a left-only gesture. Thumbs down was never read once.
- [ ] Wrong fires still open after the facing rule: thumbs up on the left hand (3 marked of 16 fired; two with the keyboard or mouse in use at that moment, one that measures like a clean thumbs up and was marked both wrong and missed, so perhaps a thumbs down was meant), and one right peace sign with the hand high in the frame and tilted 64° from upright. Too few to set a rule from.
- [ ] The marks "missed" (8 on 2026-12-17) have not been looked at.
- [x] (2026-12-17, see Evidence) The same sign again does not fire while the other hand is in view: the sign stays spent until no hand has been seen for 0.6 s or the sign has been gone for 1.5 s, and with a second hand at the mouse only the 1.5 s applies. Seen twice on 2026-12-17 evening (left thumbs up, relaxed for 0.3 s and shown again, never fired). Judge the release by the hand that made the sign, once there are repeats recorded to check a shorter wait against.
- [ ] The sign set (Adi, 2026-12-17: drop the thumbs, start from a solid set): open palm, peace, horns, little finger and index finger (see Evidence). Still to do: Adi moves his thumb actions onto the new signs and switches the thumbs off; then a few days of marks say whether the index finger, the one that came up unasked most, holds. Three fingers read cleanly and came up unasked once, so it is the next candidate.
- [x] (2026-12-17, changed: four frames count; see Evidence) A hold of 0.2 s takes five frames, not four, because four frames at 15 a second span 0.198 s. Letting four count fires 66 ms sooner and brought back two thumbs up in the replay, but also a peace sign read for four frames while a hand closed from a palm to a fist. Needs labels before it is changed.
- [ ] The camera's delay: frames reach the app a median 103 ms after the StreamCam took them (`t` minus `c`), against 13 ms for Vision and a 0.2 s hold. Part of why a gesture does not feel instant, and not something a model fixes.
- [ ] A daily cleanup of the store, once Adi says how (see Annotation and cleanup).

## Remaining Work

**Recorder: done, and what was left out on purpose**
- Done 2026-12-17: no size cap; every camera frame filmed and every clip kept (both can be switched off in its Settings); HEVC at 6 Mbit/s in one-minute clips with a key frame a second, in a folder for each day; format 3 with the build's commit, macOS, Mac and Vision revision on each file's first line; per frame the capture time, Vision's time, seconds since keyboard or mouse, Vision's confidence in the hand and the rules' own verdict; what became of each fire; a mark names the fire before it; `state`, `screen` and `record` lines say why there is or is not video.
- Left out, from the reviews of 2026-12-17:
  - A larger camera mode or more than two hands: they would change what the app itself sees, and the eval build has to see what the released app sees.
  - Body pose, to tie a hand to a person and check left and right: a second Vision request on every frame. Measure power first.
  - Marks by pose and hand from the menu, and sample-session cues for gestures that do not exist yet: worth doing when the first labels turn out too thin.
  - The recorder runs in step with the camera queue, so a disk that hangs (not one that goes away, which is handled) would stall recognition too. Not seen.
  - `t` stops while the Mac sleeps; clip lines carry a true `wall`.
  - None of the disk-failure paths has been tried with a real unplugged disk. When the recorder cannot write, or the disk is nearly full, the menu bar icon turns to a warning triangle, the menu's first line says why, and a pill says so once (2026-12-17; tried with a folder made unwritable and then writable again: it said so, and recorded again within a minute).

**Annotation and cleanup, separate from the app**
- Claude is to be the annotator and cleaner (Adi, 2026-12-17); how and how often is decided later, and it waits on the decision above about frames leaving the Mac.
- What a cleaner has beyond the pictures: `state` lines (watching, resting, paused), `screen` asleep and awake, and per frame the hands found and the seconds since keyboard or mouse. Whether a person is in an otherwise handless clip can be worked out later from the video itself, on the Mac mini, so nothing is stored for it. Mudra rests the camera after 30 minutes with nobody there, so an absence adds at most that much empty video.
- The cleaner never edits a recording. Its labels and its list of what to remove go in files of its own beside them, and removing is a separate step Adi can check. The one exception so far is a test mark renamed `test` in place.
- Labels in order of worth: marks and sample-session cues (ground truth), then model labels, then the rules' own fires (only the current rules' guess).
- Disk: about 2.4 GB for each hour the camera is on. At ten hours a day the 7.2 TiB free lasts about a year; around the clock, about four and a half months.

**Later, not now**
- A small classifier on Vision's hand points over the last half second, in place of the hand-written thresholds and the hold timer, trained on the labelled store. Its gain is firing on arrival without firing in passing.
- Later still, a small model from the image straight to gesture and hand, for hands Vision does not find. It needs far more data.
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
- 2026-12-17, evening, wrong fires: every fire of the day measured on the Mac mini (209 live fires, 22 marks "wrong" on 17 of them). Left-hand fires were the problem: 9 of 14 left peace signs and 3 of 6 left open palms were marked wrong, against 1 of 92 and 1 of 77 on the right. They were one thing, a left hand at the keyboard: seen from the back (12 of the 14 peace signs) or edge on (knuckle spread under 0.2 of the palm squared, where a hand held up gives 0.47 to 0.9), with raised fingers 1.0 to 1.8 palms long because the palm was foreshortened (a hand held up: 0.55 to 1.1). Two rules from that in `HandReader`: the peace sign needs the palm side as the open palm does, with the palm facing squarely (`minFacing` 0.3), and a raised finger longer than 1.2 palms does not count (`maxFinger`). Replay of every recording, old rules against new (`scripts/eval.sh --fires`): 221 fires become 197, none added; gone are all 14 left peace signs, 6 of 7 left open palms and 4 right-hand fires (one marked wrong, three with the hand turned over or edge on); 13 of the 17 fires marked wrong no longer fire. Installed on the Mac mini at 19:51, where a right peace sign fired two seconds later. Not yet tried on purpose with the left hand.
- 2026-12-17, evening, timing: of 253 stretches where an allowed sign was read for six frames or more, 219 fired within 0.45 s. No case of one hand's sign holding up the other's. The late ones fired two or three frames later because the hand was still arriving; raising the speed limit from 3.75 to 6 or 10 palms a second brought 8 fires forward by one frame and added 3 to 4 new ones, so it stays. The ones that never fired were the same sign shown again (see Next).
- 2026-12-17, 20:05, sign set: Adi held horns, little finger up, index up and three fingers in practice mode, right hand only. All four read as clean finger patterns (uccu, cccu, uccc, uuuc), palm facing 0.46 to 0.7. Across the day's 5.25 hours outside practice, the same patterns held five frames unasked: index up 32 times, little finger 7, horns 2 (plus 3 shown on purpose), three fingers 1. The unasked little fingers and horns were a left hand resting near the face, the finger leaning 16° to 81° and the little finger 0.43 to 0.65 palms long, against under 21° and 0.77 to 0.88 on purpose. New pose `littleFinger` (palm side, upright within 40°, at least 0.7 palms), and horns now needs the palm side and both fingers upright. Replay of every recording with every pose switched on (`scripts/eval.sh --every-pose --fires`): horns and little finger fire only where they were shown, 9 and 7 times, and nothing else changes. Installed on the Mac mini.
- 2026-12-17, 20:27, left hand and index finger: Adi showed horns and little finger with the left hand in practice mode; the replay with every pose on fires them 5 and 6 times. Index finger added as `indexFinger` at his wish, with a tighter guard than the others (palm side, within 25° of upright, at least 0.75 palms): the bare pattern was held unasked 33 times in 5.5 hours, with the guard twice, and the replay with every pose on fires it 6 times in the day, 3 in the practice run, 2 around Adi's own tries and one unasked (left hand, 15:08).
- 2026-12-17, 20:35, speed and repeats (Adi: it should feel instant, and a sign should repeat without lowering the hand). Two changes to `HoldGesture`, each replayed over every recording (304 fires). Four frames now complete a hold of 0.2 s: 283 fires come 0.07 s sooner, 7 signs that had flickered fire 1 to 3 s sooner, and 12 fire that did not before, one of them two seconds before a mark "missed" and one a left peace sign half a second after a left open palm, the closing hand this was held back for; watch the marks. The wait before the same sign can fire again with a hand in view went from 1.5 s to 0.35 s: 8 more fires, all a sign shown again 1.2 to 2.3 s after itself, none lost. Installed on the Mac mini. Not done: 30 frames a second, which would cut the camera's share of the delay and needs a power measurement first; firing again and again while a sign is held, as a setting for a gesture.
- 2026-12-17, 20:40, 30 frames a second on trial on the Mac mini (Adi: go for the higher one, decide later). `frameRate` in the app's defaults, read at launch; 15 without it, so nothing else changes. The log says `camera mode: 960×540 at 30 a second`. Cost so far only as CPU from `top`, one short sample each and with the eval build filming: Mudra 13 to 15% of a core at 15 a second, 20 to 32% at 30; the camera's own process 5.5% and 8%. A `powermetrics` measurement is still owed before this goes into a release, and it is the MacBook on battery where it matters. To go back: `defaults delete io.adithyan.mudra frameRate` and restart Mudra.
- 2026-12-17, 20:42, where the time before a fire goes (299 fires, mostly at 15 frames a second): the hold was 0.26 s every time; the hand was in view a median 0.33 s before the sign was first read, which is the person forming it; 50 fires began with a hand arriving while frames were read only four times a second; the action itself reports back 46 to 90 ms after the fire and has no wait in it. With the frame rate trial on, the slow pace is now ten times a second. Next for speed, once there is a day of recordings at 30 frames a second: a shorter hold for the signs that never came up unasked (horns, little finger), which the old recordings cannot test.
