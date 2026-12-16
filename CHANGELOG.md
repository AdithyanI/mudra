# Changes

What changed in each release. `scripts/publish.sh` puts a version's section on its GitHub release, so a release needs its section here first.

## 0.5.18

- A wide (16:9) webcam is now seen edge to edge. Mudra asked every camera for a 640×480 picture, which on such a webcam cuts an eighth off each side, so a hand near the edge was missed. It now picks a small mode of the camera's own shape: 960×540 on a 16:9 webcam, 640×480 as before on a MacBook's own camera.
- Holds register more steadily on webcams that offer only fixed frame rates. Mudra's frame-rate choice picked their slowest rate, as low as 5 frames a second, instead of the 15 it is built around.
- The log names the camera mode at each start and the size of the frames that arrive, which helps when a camera misbehaves.

## 0.5.17

The first public release.
