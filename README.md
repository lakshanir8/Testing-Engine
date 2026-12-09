# Testing-Engine

UI parity test build, branch `v1.0-test`.

Visual recreation study of ProxyFileCreator v1.8.18 as shown in the first 0:44
of the public tutorial video "How To Batch Stabilize Multiple Clips In Monarch
Smartcut Pro" (1280x720).

## Scope (source video 0:00 - 0:44, ProxyFileCreator only)

Distinct app screens in range:

1. QUEUE idle, engine paused (9.5-14.5s, again at 23.0s)
2. Add Media to Queue modal (15.0-22.5s)
3. QUEUE encoding, 6 files, 3 encoding / 3 pending (31.5-43.5s)

Also in range but not app screens:

- 0:00-9:00: video title card (Monarch branding), intro of the video itself.
- 23.5-31.0s: Windows "Select Folder Containing Video Clips" picker, an
  OS-native dialog, not part of the app UI.

## Parked / removed

- SmartCutHD Pro editor (`editor.html`): removed from this branch, parked
  locally. Out of scope per owner decision (ProxyFileCreator only).
- COMPLETED history screen: appears only after 0:44 (58s onward). The tab is
  kept in the header for parity; its content is replaced with a parked notice.
- SETTINGS and LOGS tabs: never visible anywhere in the source video. Tab
  labels kept for parity; contents are placeholders.

## Files

- `index.html` - launcher
- `pfc.html` - the full ProxyFileCreator recreation: QUEUE (idle + encoding),
  Add Media modal, mode toggle, H/W encoder + quality preset dropdowns,
  START/STOP engine simulation (progress, elapsed time, telemetry, abort,
  remove, status filters).
- `shots/` - headless-Chrome renders used for the parity self-check.

State hooks for testing: `pfc.html#modal`, `pfc.html#queued`, `pfc.html#run`
(values frozen to the 0:43.5 frame), `pfc.html#completed` (parked notice).

## Limits

- Recreation is from video frames only. No original binaries, skins, art
  assets, footage or code were copied.
- Hidden behaviour (real stabilization, encoding, licensing, file I/O) is not
  implemented and cannot be derived from a video.
