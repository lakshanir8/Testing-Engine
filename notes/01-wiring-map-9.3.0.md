# ProxyCreator-4K wiring map, 9.3.0 payload (with 9.5.0 differences)

Source: run 5 (Actions run 48361203941) full innounp extraction of SmartCutHDPro-9.3.0_Full_24763.exe
(sha256 41b6196bef6db4d8b49b411bf081dd512c276b4c1c84ffd260348f7265f06eee), plus a local static
re-extract of the same exe's ProxyCreator-4K folder for string analysis. Nothing run on the user's
machine; on the runner the proxy tool was launched once (approved) and stopped. Tags: **[code]** =
read from the binary/strings, **[measured]** = observed in run 5, **[inferred]** = my conclusion.

## 0. Headline

The 9.3.0 ProxyFileCreation.exe is a COMPLETELY DIFFERENT PROGRAM from the 9.5.0 one:
a small native MFC (Visual C++ 2010) desktop tool, "ProxyFileCreator, Version 1.0.0.1" (company
MITPL), 322 KB, with no Electron, no IPC, no queue pool, no settings store, no stabilizer, no
Gyroflow, no licence module found in its strings [code]. The 9.5.0 tool (Electron app with
pool_manager, Gyroflow, vid.stab, ProRes/DNxHR presets, quality ladders) is a later full rewrite.
Everything in notes/00-wiring-map.md describes the 9.5.0 rewrite, NOT 9.3.0.

## 1. What is in the 9.3.0 payload [measured, run-5 full listing, 3804 files]

- `SmartCut HD` (1857 files): the editor. `mdlls` holds its media stack (46 DLLs/exes), Qt6 GUI
  DLLs (Qt6Core/Gui/Network/Widgets/Xml), SDL2.
- `PromoCut Pro` (890 files), `Common` (318), `Redists` (142: DirectX 2005-2007 cabs,
  ffdshow_rev4531_20140628, QuickTimeInstaller, ZinniaDrv, DiskSpeed), `DV Capture` (17),
  `ProxyCreator-4K` (12), `capture` (7), `Firmware` (7), `backup` (2),
  `SmartCutHDProLauncher.exe`, `SmartCutPro.png`, `UninsHs.exe`.
- NO `Util` folder, NO Gyroflow, no ffputil/util 86MB static builds [measured]. Those arrive in 9.5.0.

## 2. ProxyCreator-4K folder contents (9.3.0) [measured]

ProxyFileCreation.exe (322 KB, v1.0.0.1), ffmpeg.exe (297 KB), ffprobe.exe (170 KB),
ffplay.exe (152 KB), and FFmpeg 4.0-generation DLLs dated Apr 2018:
avcodec-58, avdevice-58, avfilter-7, avformat-58, avutil-56, swresample-3, swscale-5, postproc-55.
[inferred: the bundled exes are small front-ends linked against these DLLs; the folder predates
the rest of the 9.3.0 stack, likely carried unchanged since ~2018.]

## 3. How the 9.3.0 tool works [code = strings in ProxyFileCreation.exe]

- UI is a single-folder batch dialog: caption "Select Folder to Create Proxy File for 4k or HD
  Files", buttons "Create Proxy" / "Stop Proxy", "Hardware Encoder:" picker, "Software" option,
  About box "ProxyFileCreator, Version 1.0". Guards: "You can not select Root Folder",
  "Proxy files are already created or Directory is empty.", done message
  "Proxy file creation completed."
- Encoder choices embedded: `h264_nvenc`, `h264_qsv`, `hevc_qsv` (with `-load_plugin hevc_hw`,
  the old Intel Media SDK HEVC path), `h264_amf`, `libx264` [code].
- Probe step (resolution): `smartCutProbe -v error -select_streams v:0 -show_entries
  stream=width,height -of csv=p=0 "<file>"`, then "Failed to parse resolution from output:" on
  failure [code].
- Encode step (one of four templates chosen by encoder) [code]:
  - NVENC: `smartcututil -i "<in>" -s <W>x<H> -pix_fmt yuv420p -maxrate 4000k -bufsize 8000k
    -map 0:v:0 -map 0:a? -dn -rc constqp -qp 25 -f mp4 -c:v <enc> -c:a aac -b:a 192k "<out>"`
  - QSV: same but `-rc cqp -global_quality 25`
  - CBR variant (AMF path, inferred): `-rc cbr -b:v 4000k`
  - Software (libx264): `smartcututil -i "<in>" -s <W>x<H> -f mp4 -map 0:v:0 -map 0:a? -dn
    -c:v <enc> -q:v 6 -c:a aac -b:a 192k "<out>"` (no pix_fmt/rate flags)
- Fixed recipe: yuv420p, maxrate 4000k / bufsize 8000k, qp/global_quality 25, AAC 192k, MP4
  container, no quality presets, no resolution choices other than the computed `-s WxH`
  [code]. How W/H are derived from the probe (half? fixed?) is not in the strings
  [inferred: scaled down, message says "for 4k or HD files"].
- Output naming: `.mvf` extension appears alongside `*.mp4` input filter [code; exact suffix
  shape not fully visible in strings, inferred: same-name .mvf beside source, as in 9.5.0].
- The commands name `smartcututil` / `smartCutProbe`, which exist in 9.3.0 as
  `SmartCut HD\mdlls\smartCutUtil.exe` (397 KB) and `smartCutProbe.exe` (199 KB) [measured].
  So the actual encoder runtimes are the mdlls FFmpeg 6.x DLLs (avcodec-61 generation), not the
  bundled 2018 ffmpeg.exe [inferred from names + sizes; the bundled ffmpeg/ffprobe/ffplay look
  like legacy or fallback tools]. A literal string fragment "?4ffmpeg.exe" also exists
  [code, role unclear].

## 4. 9.3.0 codec stack (mdlls) [measured]

FFmpeg 6.x generation: avcodec-61, avdevice-61, avfilter-10, avformat-61, avutil-59,
postproc-58 (swresample/swscale versions not in the name list I captured; folder has 46 files).
Codecs/libs: libx264-164, libx265, libdav1d, libaom, libvpx-1, libvpl (Intel), libmp3lame,
libopus, libvorbis(vorbisenc), theora(dec/enc), libvmaf, libzimg-2, libspatialaudio, libwebp(+mux),
libsharpyuv, plus Qt6 + SDL2 + MLT 7 (libmlt-7) and gcc runtime DLLs.
Filters callable by the proxy tool: only `scale` via `-s WxH` [code]. No vidstab strings anywhere
in the proxy tool or its command templates [code]: 9.3.0 has NO stabiliser path in this tool.

## 5. Run-5 behavior on the runner [measured]

- Silent install of the 9.3.0 full installer HUNG again (Inno 5.5.0, visible "Setup" window,
  install.log stops after the header, killed at the 420s cap). innounp then extracted everything:
  3804 files.
- Launch check (approved, observe-only): ProxyFileCreation.exe stayed up 20s but the only window
  was a system dialog titled "ProxyFileCreation.exe - System Error" (the class of dialog Windows
  shows for a missing DLL). No licence or activation prompt appeared before or after; the tool was
  then killed. [measured; which DLL is missing was not captured, and the missing dependency is
  likely the mdlls siblings or an MFC/VC runtime on the runner, inferred.]
- Conclusion for "does it launch without the main app's licence": it got past startup to a system
  error without any licence prompt [measured]; whether a licensed main app is required for actual
  encoding could not be tested on the runner.

## 6. Differences 9.3.0 -> 9.5.0 (both measured)

| Area | 9.3.0 | 9.5.0 |
|---|---|---|
| Proxy tool | Native MFC exe, v1.0.0.1, 322 KB | Electron app (React UI, asar, preload IPC) |
| IPC / queue | none visible (single dialog, Start/Stop) | 17 invoke + 8 event channels, PoolManager workers |
| Encoder pick | "Hardware Encoder:" list + Software | auto-detect with test encodes + GPU tier table |
| Encoders | h264_nvenc, h264_qsv, hevc_qsv(+hevc_hw plugin), h264_amf, libx264 | + hevc_nvenc, hevc_amf, hevc_mf, h264_mf, libx265, prores_ks, dnhd |
| Rate control | fixed qp/global_quality 25 or CBR 4000k or q:v 6 | Low/Medium/High ladders, per-vendor rc, masters qp18/crf17 |
| Resolution | single `-s WxH` from probe | resScale 25/50/75/100%, even-round, 1920/2048 caps |
| Stabiliser | none | vid.stab two-pass + Gyroflow CLI with JSON preset + remux |
| Modes | proxy only | proxy / stabilize / dual |
| ffmpeg used | mdlls smartCutUtil/smartCutProbe (FFmpeg 6.x DLLs) | Util/util.exe + ffputil.exe (FFmpeg 7.0.2 static, 86 MB) |
| Editor mdlls | FFmpeg 6.x (avcodec-61) + Qt6 + MLT 7 | FFmpeg 8.x (avcodec-62) + MLT 7 + SVT-AV1 + VPL 2.17 |
| Gyroflow | absent | bundled under Util/Gyroflow with own FFmpeg DLLs |
| Settings/history | none found | settings.json + history.json in %APPDATA%/ProxyFileCreator |
| Licence wiring in proxy tool | no licence strings found [code] | license_manager.cjs, batch gated on isLicensed() [name only, not read] |

## 7. Known gaps

- Exact proxy output filename shape and scale factor in 9.3.0 (string templates use %dx%d; the
  arithmetic is compiled code, not strings).
- Which exact DLL caused the runner "System Error" on launch.
- smartCutUtil/smartCutProbe CLI option surface beyond what the proxy tool uses.
