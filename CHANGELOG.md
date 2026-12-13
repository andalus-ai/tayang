# Changelog

## Unreleased
- Speed ramps: eased speed changes inside a clip (slow down, speed up, slow-mo to normal, hero time). A clip is
  cut into 8 adjacent pieces with smoothly changing speeds; later clips ripple, keyframes keep their place in the
  source, audio changes tempo with each piece.

## 0.1.0-rc.2 (2026-12-06)
Headlines: transition styles, audio tools, subtitles (import, style, export), colour/rotate/flip effects, a project
browser, hardware-accelerated export, and a much faster timeline. Details:
- Subtitle styling: outline and background box (preview + export), one-click presets (Classic, Boxed, Yellow,
  Plain) that restyle a whole subtitle track, and `.srt` / `.vtt` export from any text track (import and export round-trip).
- Audio: detach a video's sound onto an audio track, mute a clip, per-track volume, and loudness
  normalisation (-16 LUFS) as an export option.
- Transition styles for crossfades: wipes (4 directions), circle iris and slides, chosen per clip in the Inspector.
  Export uses animated soft-edge masks / time-driven overlay motion; the preview clips and slides the same way.
- Project browser (open / delete saved projects), SRT + WebVTT subtitle import onto a text track, brightness /
  contrast / saturation and rotate / flip effects (preview + export), phone-width top bar menu.
- Hardware-accelerated export (VideoToolbox, MediaCodec, NVENC/Quick Sync/AMF) with automatic software fallback;
  every export is verified with the media probe, so an encoder that exits 0 with an unusable file (seen with
  MediaCodec on the Android emulator) falls back to x264 instead of reporting success.
- VideoToolbox now uses constant-quality mode (`-q:v` 45 / 60 / 72), matched to x264 CRF 28 / 23 / 18. Measured on
  screen text, flat animation and graded footage: SSIM stays within ~0.002 across content types (fixed bitrate
  varied by ~0.006 and needed 2-2.6x x264's bits on screen content). Bitrate mode remains the fallback (Intel Macs).
- Hardware bitrates for the other encoders retuned from measurements: 0.03 / 0.06 / 0.12 bits per pixel (draft / standard / high).
  On the macOS runner VideoToolbox matched x264-standard quality (SSIM 0.989) at 0.06 bpp, and is up to
  1.6-2.7x faster than x264 at high quality (720p).
- Performance: playback ticks on a 400-clip project 29 ms → 8.7 ms (debug, headless): per-clip state selection,
  structure-only clips layer, repaint boundaries, off-screen clip culling. Benchmarks in `test/perf_test.dart`.
- Export speed (1080p, 6 s, 4-core CI): fades+transform 9.9 s → 3.7 s, picture-in-picture 5.0 s → 3.1 s,
  combined project 6.7 s → 4.2 s; every 1080p scenario now renders faster than real time (0.3–0.75x).
  4K: plain 1.0x, keyframed opacity 2.0x real time. Benchmarks in `test/integration/export_perf_test.dart`.
- Gestures: clips follow the pointer exactly, trim handles are relative, vertical drags change track.
- Fixed inspector keyframe buttons overflowing the panel.

## 0.1.0-rc.1
- Multi-track timeline: move, trim, split, ripple delete, duplicate, copy/paste, snapping, undo/redo.
- Effects: speed, volume, opacity, fades, keyframes, scale/position, crossfades, dip transitions, picture-in-picture, text.
- Thumbnails and audio waveforms; media relinking; autosave and crash log.
- FFmpeg export (480p–4K) via FFmpegKit, or system FFmpeg on Linux.
- Release workflow for Android, Windows, macOS and Linux.
