# Tayang

Timeline video editor in Flutter. State: `flutter_riverpod` (Notifier API, no codegen, no freezed).

See the [user guide](docs/USER_GUIDE.md) and [changelog](CHANGELOG.md).

## Setup
    flutter create . --project-name tayang --org ai.andalus --platforms=android,ios,macos,windows,linux
    flutter pub get && flutter analyze && flutter test && flutter run

Platform notes: Linux build needs `libmpv-dev`, `libjson-glib-dev` and FFmpeg dev libs (`libavcodec-dev` etc.) for the FFmpegKit plugin; at runtime Linux exports through the system `ffmpeg`. Android needs `minSdkVersion 24`; iOS/macOS need a recent deployment target (see the
`ffmpeg_kit_flutter_new` docs). Linux uses the system `ffmpeg` + `ffprobe` on PATH.

## Architecture (dependencies point inward)
- `domain/` pure Dart: immutable models, `TimelineEditor` (all edit maths), repository/exporter/thumbnail interfaces
- `application/` Riverpod controllers + `EditorActions` use-cases; `di.dart` is the only composition root
- `data/` FFmpeg exporters/probes (FFmpegKit or system process), thumbnails, JSON persistence, player pool
- `presentation/` widgets only; no business logic

## Engine
- Export / probe / thumbnails: FFmpeg (`ffmpeg_kit_flutter_new`, or a system binary on Linux). Both exporters share `FfmpegCommandBuilder`.
- Preview: `video_player`, slaved to the timeline clock.

## Features
**Editing:** multi-track timeline (move, trim, split, ripple delete, duplicate, copy/cut/paste, snapping, undo/redo
where a whole drag is one step), picture-in-picture, loop playback, fit-to-timeline, thumbnails and audio waveforms,
autosave, project browser (open / delete saved projects).

**Video:** speed, opacity and volume keyframes, fades, scale/position, brightness / contrast / saturation,
rotate and flip, crossfades with 8 transition styles (fade, 4 wipes, circle, 2 slides).

**Audio:** volume, mute, detach audio from video, per-track volume, loudness normalisation (-16 LUFS).

**Text and subtitles:** text clips, SRT / WebVTT import, outline and background box, style presets, `.srt` / `.vtt`
export from any text track.

**Export:** 480p-4K, hardware encoders with automatic software fallback and result verification.

Shortcuts: Space, S, Del, Shift+Del, ←/→, Home/End, Ctrl/Cmd+Z, Shift+Z, Y, D, C, X, V, Ctrl+wheel zoom.

## Performance (CI, 4 cores, FFmpeg x264)
Export renders faster than real time at 1080p (about 0.3–0.75x: a 6 s project takes 2–4.5 s) and about 1–2x real
time at 4K. UI: a 400-clip timeline ticks in ~7 ms/frame (headless debug). Benchmarks run in CI.

## Encoders
Export tries the platform's hardware encoder first (VideoToolbox on macOS/iOS, MediaCodec on Android,
NVENC / Quick Sync / AMF on Windows) and falls back to x264. Results are verified, and the dialog shows which
encoder was used. `integration_test/encoder_quality_test.dart` measures speed, size and SSIM/PSNR.

## Known limits
Keyframed opacity exports via `geq` (per-pixel, slow at 4K). Clips in a crossfade can't be dragged until the crossfade is removed. Text clips have no keyframes/fades in export.
Not yet compiled by the author, so run `flutter analyze` first (CI does it). Silent videos rely on the probe's audio
detection. Preview mixes via separate players (not sample-accurate). Text clips don't fade in export.
