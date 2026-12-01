import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tayang/data/export/process_video_exporter.dart';
import 'package:tayang/domain/export/video_exporter.dart';
import 'package:tayang/domain/models/media_asset.dart';
import 'package:tayang/domain/models/project.dart';
import 'package:tayang/domain/models/track.dart';
import 'package:tayang/domain/services/timeline_editor.dart';

/// Real FFmpeg, measured loudness: track volume, mute, detached audio and
/// loudness normalisation. Skipped without ffmpeg.
bool _hasFfmpeg() {
  try {
    return Process.runSync('ffmpeg', ['-version']).exitCode == 0;
  } catch (_) {
    return false;
  }
}

void main() {
  final available = _hasFfmpeg();
  const editor = TimelineEditor();
  late Directory dir;
  late String loudPath; // 440 Hz at -12 dB
  late String quietPath; // 440 Hz at -30 dB

  Future<String> source(String name, String level) async {
    final path = '${dir.path}/$name.mp4';
    final r = await Process.run('ffmpeg', [
      '-loglevel', 'error', '-y',
      '-f', 'lavfi', '-i', 'color=c=black:s=320x180:r=15:d=8',
      '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=44100:duration=8,volume=$level',
      '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-b:a', '192k', '-shortest', path,
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    return path;
  }

  setUpAll(() async {
    if (!available) return;
    dir = await Directory.systemTemp.createTemp('tayang_audio_');
    loudPath = await source('loud', '-12dB');
    quietPath = await source('quiet', '-30dB');
  });

  tearDownAll(() async {
    if (available) await dir.delete(recursive: true);
  });

  Project project(String path) {
    final a = MediaAsset(
      id: 'a', path: path, name: 'a', kind: MediaKind.video,
      duration: const Duration(seconds: 8),
    );
    final p = Project(
      id: 'p', name: 'audio', assets: [a],
      tracks: const [
        Track(id: 'v', kind: TrackKind.video, name: 'V'),
        Track(id: 'aud', kind: TrackKind.audio, name: 'A'),
      ],
    );
    return editor.addClipFromAsset(p, a, clipId: 'c', newTrackId: 'x', trackId: 'v');
  }

  Future<String> render(Project p, String name, {bool normalize = false}) async {
    final out = '${dir.path}/$name.mp4';
    final events = await ProcessVideoExporter()
        .export(
          p,
          ExportSettings(height: 180, fps: 15, quality: ExportQuality.draft, normalizeAudio: normalize),
          outputPath: out,
        )
        .toList();
    expect(events.last, isA<ExportDone>(),
        reason: events.last is ExportFailed ? (events.last as ExportFailed).message : null);
    return out;
  }

  /// Mean level in dB as measured by FFmpeg's volumedetect.
  Future<double> meanVolume(String path) async {
    final r = await Process.run(
        'ffmpeg', ['-hide_banner', '-i', path, '-af', 'volumedetect', '-vn', '-f', 'null', '-']);
    final m = RegExp(r'mean_volume:\s*(-?[\d.]+) dB').firstMatch('${r.stderr}');
    expect(m, isNotNull, reason: 'no volumedetect output: ${r.stderr}');
    return double.parse(m!.group(1)!);
  }

  Future<List<String>> streamTypes(String path) async {
    final r = await Process.run('ffprobe', [
      '-v', 'error', '-show_entries', 'stream=codec_type', '-of', 'json', path,
    ]);
    final info = jsonDecode(r.stdout as String) as Map<String, dynamic>;
    return [for (final s in info['streams'] as List) (s as Map)['codec_type'] as String];
  }

  final skip = available ? false : 'ffmpeg not installed';
  const timeout = Timeout(Duration(minutes: 4));

  test('track volume 0.25 lowers the level by about 12 dB', () async {
    final base = await meanVolume(await render(project(loudPath), 'base'));
    final p = editor.updateTrack(project(loudPath), 'v', (t) => t.copyWith(volume: 0.25));
    final lowered = await meanVolume(await render(p, 'vol025'));
    expect(base - lowered, closeTo(12.0, 2.0), reason: 'base $base dB, lowered $lowered dB');
  }, skip: skip, timeout: timeout);

  test('track volume 2.0 raises the level by about 6 dB', () async {
    final base = await meanVolume(await render(project(quietPath), 'qbase'));
    final p = editor.updateTrack(project(quietPath), 'v', (t) => t.copyWith(volume: 2.0));
    final raised = await meanVolume(await render(p, 'vol2'));
    expect(raised - base, closeTo(6.0, 2.0), reason: 'base $base dB, raised $raised dB');
  }, skip: skip, timeout: timeout);

  test('a muted clip exports without an audio stream', () async {
    final p = editor.updateClip(project(loudPath), 'c', (c) => c.copyWith(muted: true));
    final types = await streamTypes(await render(p, 'muted'));
    expect(types, ['video']);
  }, skip: skip, timeout: timeout);

  test('detached audio plays at the same level from its own track', () async {
    final base = await meanVolume(await render(project(loudPath), 'dbase'));
    final detached = editor.detachAudio(project(loudPath), 'c', newClipId: 'ca', newTrackId: 'ta');
    expect(detached.clipById('c')!.muted, isTrue);
    final out = await render(detached, 'detached');
    expect(await streamTypes(out), containsAll(['video', 'audio']));
    expect(await meanVolume(out), closeTo(base, 1.5));
  }, skip: skip, timeout: timeout);

  test('track volume applies to detached audio too (set on the audio track)', () async {
    final base = await meanVolume(await render(project(loudPath), 'tbase'));
    var p = editor.detachAudio(project(loudPath), 'c', newClipId: 'ca', newTrackId: 'ta');
    p = editor.updateTrack(p, 'aud', (t) => t.copyWith(volume: 0.5));
    final out = await meanVolume(await render(p, 'detached_half'));
    expect(base - out, closeTo(6.0, 2.0), reason: 'base $base dB, half $out dB');
  }, skip: skip, timeout: timeout);

  test('loudness normalisation brings a quiet clip close to the target level', () async {
    final quiet = await meanVolume(await render(project(quietPath), 'nq'));
    final loud = await meanVolume(await render(project(quietPath), 'nq_norm', normalize: true));
    expect(loud - quiet, greaterThan(8.0), reason: 'quiet $quiet dB -> normalised $loud dB');
    expect(loud, greaterThan(-24.0));
  }, skip: skip, timeout: timeout);

  test('normalisation also tames a loud clip toward the same level', () async {
    final normalisedQuiet = await meanVolume(await render(project(quietPath), 'a_q', normalize: true));
    final normalisedLoud = await meanVolume(await render(project(loudPath), 'a_l', normalize: true));
    expect((normalisedQuiet - normalisedLoud).abs(), lessThan(4.0),
        reason: 'quiet -> $normalisedQuiet dB, loud -> $normalisedLoud dB');
  }, skip: skip, timeout: timeout);
}
