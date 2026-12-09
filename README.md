# Testing-Engine

UI parity test build, branch `v1.0-test`.

Visual recreation study of the screens shown in the public tutorial video
"How To Batch Stabilize Multiple Clips In Monarch Smartcut Pro" (1280x720, ~115 s).

## Files

- `index.html` - launcher
- `pfc.html` - ProxyFileCreator v1.0.18 (batch stabilize / proxy queue utility):
  QUEUE (idle + encoding states), COMPLETED history, SETTINGS / LOGS placeholders
  (not visible in the source video), Add Media to Queue modal, simulated engine
  (START/STOP, progress, telemetry, abort/remove, filters, search).
- `editor.html` - SmartCutHD Pro V 9.5.0 NLE layout: menu bar, preview monitor,
  media bin (9 tabs, project tree, thumbnail grid), timeline (4 tracks, clips,
  draggable playhead), toolbox.
- `shots/` - headless-Chrome renders used for the parity self-check.

Open `index.html` in any browser. No build step, no dependencies.

State hooks for testing: `pfc.html#modal`, `pfc.html#queued`, `pfc.html#run`,
`pfc.html#completed`.

## Scope and limits

- Recreation is from video frames only. No original binaries, skins, art assets,
  footage or code were copied; thumbnails are gradient placeholders.
- Hidden behaviour (real stabilization, encoding, licensing, file I/O) is not
  implemented and cannot be derived from a video.
- SETTINGS and LOGS tabs were never shown in the source; they are placeholders.
- OS-native dialogs in the video (Windows file pickers, Explorer windows) belong
  to the OS, not the app, and are not recreated.
