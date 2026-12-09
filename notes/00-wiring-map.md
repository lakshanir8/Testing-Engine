# ProxyCreator-4K wiring map (codec + backend)

Source: static read of the full SmartCutHD Pro 9.5.0 payload (local extract), mainly
`ProxyCreator-4K/resources/app.asar` -> `electron/*.cjs`, plus the SmartCut HD `mdlls` and `Util` trees.
Nothing here was run or activated. Tags: **[code]** = read directly from source, **[inferred]** = my conclusion from code context.
Licence: `license_manager.cjs` exists and its IPC/status wiring is listed by name only; its internals were not read (standing rule).

## 1. Modules (Electron main process, all .cjs)

| Module | Role [code] |
|---|---|
| `main.cjs` | App entry. Single-instance lock, window creation (1280x820, contextIsolation on, sandbox off, preload bridge), all `ipcMain.handle` registrations, owns PoolManager and LicenseManager lifecycles. |
| `preload.cjs` | contextBridge: exposes `window.electronAPI` to the renderer; 1:1 wrappers over IPC invoke channels + event subscriptions. |
| `settings_store.cjs` | AppData dir (`%APPDATA%/ProxyFileCreator`), settings.json load/save, default output dir (`~/Videos/Proxies`), and the ffmpeg/ffprobe path resolution (see section 5). |
| `media_probe.cjs` | ffprobe wrapper: JSON probe of format+streams, gyro telemetry detection, existing-output detection on disk, proxy resolution math (`getProxyResolution`), folder scan for video files, concurrent probing (5 at a time, chunked callbacks). |
| `encoder_detect.cjs` | Hardware encoder detection: runs `ffmpeg -encoders`, enumerates GPUs via PowerShell `Win32_VideoController`, test-encodes each candidate, and the GPU tier table for auto-concurrency. |
| `ffmpeg_commands.cjs` | Pure command builder: `buildFFmpegCommand(...)` produces the full argv and output path per mode/codec/quality/preset. Also `buildOutputFilename`. |
| `pool_manager.cjs` | The engine: queue, worker slots, spawning ffmpeg/Gyroflow, progress parsing, dual-mode staging, remux, error handling, all UI events. |
| `history_store.cjs` | `history.json` in AppData: load/save/add (dedup by outputPath)/clear. |
| `system_monitor.cjs` | Telemetry for the UI dashboard (see 3.4 caveat). |
| `video_geometry.cjs` | Display Matrix / rotate-tag handling so portrait video probes scale correctly. |
| `license_manager.cjs` | Name only. Wired as: constructed with `{ app }`, `.start()`, `.check()`, `.getStatus()`, `.isLicensed()`, `.dispose()`, emits `status`. Internals not read. |

Renderer: React app in `dist/assets/index-*.js` (built by Vite) [code]; talks to main only through `electronAPI` [code].

## 2. IPC channels [code]

Renderer -> main (invoke/handle):
`get-license-status`, `retry-license`, `select-files`, `select-folder`, `select-output-folder`,
`get-settings`, `save-settings`, `get-history`, `add-history-item`, `clear-history`,
`get-app-version`, `get-system-telemetry`, `get-detected-encoders`, `probe-files`,
`start-batch`, `stop-batch`, `open-in-explorer`.

Main -> renderer (send/on):
`license-status`, `probe-files-chunk`, `progress-update`, `item-status-changed`,
`item-completed`, `batch-finished`, `batch-stopped`, `log-message`.

`start-batch` flow [code]: main re-checks licence (`licenseManager.check()`), refuses if a batch is
starting/running (guard flags `batchStarting` + `batchRequest` generation counter so cancelled-run
callbacks cannot touch a retry), builds a fresh PoolManager per run, calls `startBatch(params)`.
Params: `{ queue, outputDir, encoderCodec, qualityLevel, customPreset, resScale, maxBitrate, maxConcurrent, taskMode, stabOpts }`.

Licence enforcement points [code]: `startBatch` IPC handler (pre-check), `PoolManager.startBatch`
(throws 'A valid Proxy Creator license is required.'), `spawnWorker` (throws if licence lost),
`canProcess()` (stops batch if licence lost mid-run), `license-status` event stops a running batch.

## 3. Job queue and concurrency (pool_manager)

- Queue items carry `status` (`pending` -> `encoding` -> `complete`/`failed`), `progress`, `mediaInfo`, `outputPath`, `errorReason` [code].
- `_fillWorkerSlots()` keeps `activeWorkers.size < maxConcurrent`; each worker is an async `_runWorker(item)`; when slots empty and no pending items, emits `batch-finished` [code].
- `stopBatch()` kills every spawned child, resets `encoding` items back to `pending` with progress 0, emits `batch-stopped` [code].
- Concurrency is auto-set from the GPU tier table by encoder family [code]:
  - NVENC -> `maxNvenc`, AMF -> `maxAmf`, QSV -> `maxQsv || 3`, MF -> `maxMf`, else user `maxConcurrent` or 3.
  - Tier table [code]: Intel Arc flagship {nvenc 3, amf 2, qsv 4, mf 6}; RTX 5090/5080/4090/4080/3090 {6,4,4,6}; RTX 5070/5060/4070/4060/3080/3070 {4,3,3,5}; AMD 9900/9800/8900/7900 {3,4,3,6}; default: `maxMf = clamp(3..6, cpuCores/4)`, nvenc 3, amf 2, qsv 3.
- Settings default `concurrentJobs: 3`, `processPriorityLevel: 75`, `encoderEngine: 'Auto'` [code]. I did not find process-priority being applied to spawned children in the files read [inferred: setting is stored but unwired].
- Telemetry caveat [code]: `system_monitor.cjs` CPU% is real (os.cpus delta), RAM% is real, but **GPU% is simulated** - random numbers in fixed ranges chosen by the active encoder (e.g. NVENC 80-95, idle 1-5). Treat the GPU meter as decoration.

## 4. Settings (settings_store) [code]

Defaults: `defaultOutputPath = ~/Videos/Proxies` (created), `interfaceTheme 'High Contrast Dark'`,
`autoPurgeLogs 'After 7 Days'`, `soundOnCompletion true`, `systemOsAlerts true`, `failureWarning false`,
`encoderEngine 'Auto'`, `concurrentJobs 3`, `processPriorityLevel 75`, `advancedFlags ''`.
Persisted to `%APPDATA%/ProxyFileCreator/settings.json`; `advancedFlags` is stored but I found no use of it in the command builder [inferred: unwired].

## 5. How the tools are found and launched

ffmpeg (encode) [code], first hit wins:
1. `X:\SmartCut HD\SmartCut HD\Util\util.exe`  (hardcoded companion of the main app)
2. `<app.asar.unpacked>/../ffmpeg/bin/ffmpeg.exe` (or `util.exe`)
3. same under `__dirname/..` (unpacked dev layout)
4. same under `process.cwd()`
5. bare `ffmpeg` on PATH.

ffprobe (probe) [code]: same ladder with `ffputil.exe` / `ffprobe.exe`, primary `X:\SmartCut HD\SmartCut HD\Util\ffputil.exe`.
So in a real install the proxy tool drives the main app's own 86 MB static ffmpeg pair (`util.exe` = encode, `ffputil.exe` = probe) [inferred from names+sizes+usage].

Gyroflow [code], first hit wins: `X:\SmartCut HD\SmartCut HD\Util\Gyroflow\Gyroflow.exe` (and lowercase variants), then `../Gyroflow[|gyroflow]/Gyroflow.exe` relative to the app, then `C:\Program Files\Gyroflow\Gyroflow.exe`.
Used only when: mode is stabilize/dual AND the probe found gyro telemetry AND the binary exists [code]. If the Gyroflow run fails, the code logs a warning and falls back to FFmpeg VidStab [code].

All spawning goes through `spawnWorker(binary, args, { cwd, windowsHide: true })` which registers the child in a kill set [code].

## 6. Exact command-line shapes [code]

Probe (ffprobe):
`ffputil.exe -v quiet -print_format json -show_format -show_streams <file>`

Encoder self-test (per candidate, 5 s timeout):
`util.exe -y -f lavfi -i nullsrc=s=256x256:d=0.04 -c:v <codec> -f null -`

Proxy (single pass), argv order:
`-y -fflags +genpts -i <in> -vsync 0 -c:v <codec> <rate-control block> -pix_fmt <fmt> [color tags] [-bsf:v h264_metadata=...] [-vf scale=W:H] -c:a aac -b:a <rate> [-c:a:N copy] -map 0:v:0 -map 0:a? -map_metadata 0 -movflags +faststart -f mp4 <out>.mvf`

Stabilize via VidStab, pass 1 (motion analysis):
`-y -i <in> -vf vidstabdetect=shakiness=6:accuracy=15:result=<base>_<ext>_motion.trf -f null -`
Pass 2 = the proxy command with `vidstabtransform=input=<trf>:optzoom=2:smoothing=30:interpol=bicubic[,unsharp=...]` prepended to the filter chain, full resolution, master rate control (qp 18 / crf 17 / 25M).

Dual = stabilize master first (VidStab or Gyroflow), then a proxy pass whose input is the `_Stabilized` master, output beside it in a `dual/` subfolder.

Gyroflow CLI:
`Gyroflow.exe <input> -r <nvidia|intel|amd|apple m|auto> --stdout-progress --preset <json>`
The JSON preset [code]: version 2; stabilization {smoothing = gyroSmoothness/100 (default 0.5), max_crop = gyroMaxCrop/100 (default 0.15), fov 1.0, zooming_method 1, max_zoom 110, adaptive_zoom_speed 4, correction_amount 1, adapt_aspect_ratio false}; output {output_path, source W/H, codec H.264/AVC | H.265/HEVC | ProRes, pixel_format YUV420P | NV12 | P010LE, use_gpu true, audio true, pad_audio true}.
10-bit sources on the H.264 path are auto-rerouted to H.265/HEVC (no 10-bit H.264 hardware encode) [code].
After Gyroflow, an ffmpeg remux copies the stabilized video + source audio and restores source metadata:
`-y -i <gyro_out> -i <source> -c copy -map 0:v:0 -map 1:a? -map_metadata 1 -movflags +faststart <out>` [code].

Rate-control blocks per encoder (proxy / master) [code]:
- NVENC: `-preset p1|p6 -rc constqp -qp 26|22|18|18 -g 24`
- QSV: `-preset veryfast|medium -global_quality <qp> -g 24`
- AMF: `-quality speed|quality -rc cqp -qp_p <qp> -qp_i <qp> -g 24`
- Media Foundation: `-rate_control quality -quality 65|75|85|85 -b:v <bitrate|25M> -g 24`
- libx264/libx265: `-preset fast|medium -crf 25|21|17|17 -g 24`
- other: `-b:v <bitrate|25M> -maxrate <1.25x|30M> -bufsize <2x|50M> -g 24`

Quality ladder [code]: Low 2M/2.5M/4M + aac 128k; Medium 8M/10M/16M + 192k; High 20M/25M/40M + 256k.
qp ladder Low/Medium/High = 26/22/18; crf = 25/21/17; masters always qp 18 / crf 17 / 25M.

ProRes override [code]: `-c:v prores_ks -profile:v 0|2|3 (Proxy|LT|HQ) -pix_fmt yuv422p10le` + BT.709 tags + `-c:a pcm_s24le -f mov`.
DNxHR override [code]: `-c:v dnhd -profile:v dnxhr_lb|dnxhr_sq -pix_fmt yuv422` + BT.709 tags + `-c:a pcm_s24le -f mxf`.
HEVC override [code]: maps h264_* selection to the matching hevc_* (nvenc/amf/qsv/mf) else libx265.

Pixel format / color [code]: source range preserved - yuvj/pc stays pc (with scale in/out_range=pc and `h264_metadata=video_full_range_flag=1` on NVENC/QSV/AMF); 10-bit/4:2:2 sources get p010le on HEVC hw, yuv420p on H.264 hw; valid source primaries/trc/space/range tags are passed through when recognized.

## 7. Progress parsing [code]

- ffmpeg: parse stderr lines for `time=HH:MM:SS.xx`, `fps=`, `bitrate=`, `speed=`; progress = time/duration*100. In stabilize/dual VidStab, pass 1 maps 0-50%, pass 2 maps 50-100% (dual proxy step: 75-100%). Gyroflow dual proxy step maps 50-100%.
- Gyroflow: `--stdout-progress`; lines containing "Synchronization progress" map 0-50%, "Rendering progress" 50-100%; per-frame lines are filtered out of the log to avoid UI freeze; UI updates only on integer % change.
- Events: `progress-update {id, progress, fps, bitrate, speed}`; stage names ride in the `bitrate` field during Gyroflow/dual steps (e.g. 'Gyro Sync (1/2)').

## 8. Error handling [code]

- ffprobe failure (nonzero exit, bad JSON, spawn error): resolve with a placeholder 1920x1080/23.976/UNKNOWN record, never reject.
- ffmpeg exit != 0: log full stderr as ERROR, delete zero-byte output, delete the `.trf` sidecar, mark item failed with `errorReason`, keep the batch going.
- Gyroflow failure: special-case AMD driver < 23.30 (hevc_amf) with a driver-update WARN; otherwise fall back to VidStab for that item.
- Encoder self-test failure: parsed for known driver messages ('minimum required Nvidia driver', 'nvenc API version') and surfaced as per-encoder warnings.
- Licence lost mid-run: `canProcess()` false -> batch stopped, children killed, encoding items reset to pending.
- Success check after Gyroflow: exit code 0 AND output file exists with size > 0.

## 9. File naming [code]

- proxy: `<original filename incl ext>.mvf` beside the source (or chosen output dir). `.mvf` is an MP4 stream (`-f mp4`), their own extension.
- stabilize: `<base>_Stabilized<ext>` beside the source.
- dual: master `<base>_Stabilized<ext>` + proxy `<base>_Stabilized<ext>.mvf`, both in a `dual/` subfolder beside the source.
- VidStab sidecar: `<base>_<ext>_motion.trf` in the source dir (deleted on pass-2 failure).
- Gyroflow temp: `<base>_temp_gyro<ext>` during the remux swap.
- Folder scan skips `*.mvf` and anything containing `_stabilized`.
- Probing detects existing outputs on disk (per mode) so completed items show size and can be skipped [code; skip-or-redo decision is made UI-side, inferred].

Accepted input extensions [code]: mp4, mov, mxf, mkv, avi, webm, r3d, braw, mpg, mpeg, ts, m2ts, mts.

## 10. Codec / encoder / filter inventory

ProxyCreator app code references [code]: encoders h264_nvenc, hevc_nvenc, h264_qsv, hevc_qsv, h264_amf, hevc_amf, h264_mf, hevc_mf, libx264, libx265, prores_ks, dnhd (DNxHR); filters vidstabdetect, vidstabtransform, unsharp, scale, h264_metadata (bsf); audio aac, pcm_s24le, plus copy-through of aac/mp3/ac3/eac3/alac.

Bundled FFmpeg builds (measured file versions, run-3 unpack + local extract):
- `SmartCut HD/Util/util.exe` and `ffputil.exe`: ~86 MB static builds, self-report "FFmpeg version 7.0.2-essentials_build-www.gyan.dev". These are what the proxy tool drives [code: path ladder + inferred: role split].
- `SmartCut HD/mdlls`: FFmpeg 8.x-generation DLLs (avcodec-62 62.28.102, avdevice-62, avfilter-11 11.14.102, avformat-62 62.12.102, avutil-60 60.26.102, swresample-6 6.3.102, swscale-9 9.5.102) + libx264-165 (0.165.3222M), libx265-216 (4.2+1), libdav1d 7.0.0, libaom, libSvtAv1Enc-4, libvpx-1, libvpl-2 (2.17, Intel QSV runtime), libmp3lame, libopus, libvorbis, theora, libvmaf, zimg, MLT 7 (libmlt-7, libmltcore, libmltavformat), smartCutProbe.exe, smartCutUtil.exe. This set serves the editor (SmartCut HD), not the proxy tool [inferred].
- `Util/Gyroflow`: own FFmpeg DLL set (avcodec-62 62.11.100 etc.) for its rendering engine.

## Known gaps
- 9.3.0 payload contents: unverified (run-4 unpack was cut early by my workflow bug; fixed run pending).
- Whether ProxyFileCreation.exe launches without the main app's licence: untested on a runner.
- Renderer-side queue building, stabOpts field names from the UI, and where maxBitrate custom values surface: in the minified renderer bundle, not yet mapped [inferred: mirrors the IPC params].
