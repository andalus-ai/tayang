import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tayang/data/export/process_video_exporter.dart';
import 'package:tayang/domain/export/video_exporter.dart';
import 'package:tayang/domain/models/media_asset.dart';
import 'package:tayang/domain/models/project.dart';
import 'package:tayang/domain/models/speed_ramp.dart';
import 'package:tayang/domain/models/track.dart';
import 'package:tayang/domain/services/timeline_editor.dart';

/// Real FFmpeg: a ramped clip exports to the length the timeline says, with sound,
/// and there is no gap (black frame) where the pieces meet. Skipped without ffmpeg.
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
  late String redPath;

  setUpAll(() async {
    if (!available) return;
    dir = await Directory.systemTemp.createTemp('tayang_ramp_');
    redPath = '${dir.path}/red.mp4';
    final r = await Process.run('ffmpeg', [
      '-loglevel', 'error', '-y',
      '-f', 'lavfi', '-i', 'color=c=red:s=320x180:r=15:d=8',
      '-f', 'lavfi', '-i', 'sine=frequency=440:duration=8',
      '-c:v', 'libx264', '-crf', '14', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-shortest', redPath,
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
  });

  tearDownAll(() async {
    if (available) await dir.delete(recursive: true);
  });

  Future<String> render(Project p, String name) async {
    final out = '${dir.path}/$name.mp4';
    final events = await ProcessVideoExporter()
        .export(p, const ExportSettings(height: 180, fps: 15, quality: ExportQuality.draft),
            outputPath: out)
        .toList();
    expect(events.last, isA<ExportDone>(),
        reason: events.last is ExportFailed ? (events.last as ExportFailed).message : null);
    return out;
  }

  Future<List<int>> pixel(String video, double at) async {
    final r = await Process.run(
      'ffmpeg',
      ['-loglevel', 'error', '-ss', '$at', '-i', video, '-frames:v', '1',
       '-vf', 'crop=1:1:160:90,format=rgb24', '-f', 'rawvideo', '-'],
      stdoutEncoding: null,
    );
    final bytes = r.stdout as List<int>;
    expect(bytes.length, 3, reason: 'no frame at ${at}s');
    return bytes;
  }

  final skip = available ? false : 'ffmpeg not installed';

  for (final speed in [0.5, 0.25]) {
    test('plain ${speed}x slow motion shows its picture right up to the end', () async {
      final a = MediaAsset(
        id: 'a', path: redPath, name: 'a', kind: MediaKind.video,
        duration: const Duration(seconds: 2), hasAudio: false,
      );
      var p = Project(
        id: 'p', name: 's', assets: [a],
        tracks: const [Track(id: 'v', kind: TrackKind.video, name: 'V')],
      );
      p = editor.addClipFromAsset(p, a, clipId: 'c', newTrackId: 'x');
      p = editor.setSpeed(p, 'c', speed);
      final end = p.clipById('c')!.end.inMicroseconds / 1e6;

      final out = await render(p, 'slow_$speed');
      for (final t in [end - 0.4, end - 0.2, end - 0.1, end - 0.04]) {
        final px = await pixel(out, t);
        expect(px[0] > 200 && px[2] < 60, isTrue,
            reason: '${speed}x: red expected at ${t.toStringAsFixed(2)}s (clip ends $end), got $px');
      }
    }, skip: skip, timeout: const Timeout(Duration(minutes: 3)));
  }

  for (final preset in SpeedRampPreset.values) {
    test('${preset.name}: exports with the planned length, sound, and no gaps', () async {
      final a = MediaAsset(
        id: 'a', path: redPath, name: 'a', kind: MediaKind.video,
        duration: const Duration(seconds: 8),
      );
      var p = Project(
        id: 'p', name: 'r', assets: [a],
        tracks: const [Track(id: 'v', kind: TrackKind.video, name: 'V')],
      );
      p = editor.addClipFromAsset(p, a, clipId: 'c', newTrackId: 'x');
      var n = 0;
      p = editor.applySpeedRamp(p, 'c', preset.factors(), clipIdFactory: () => 'piece${n++}');
      final pieces = [...p.trackById('v')!.clips]..sort((x, y) => x.start.compareTo(y.start));
      expect(pieces.length, 8);

      final out = await render(p, preset.name);

      final probe = await Process.run('ffprobe', [
        '-v', 'error', '-show_entries', 'format=duration:stream=codec_type', '-of', 'json', out,
      ]);
      final info = jsonDecode(probe.stdout as String) as Map<String, dynamic>;
      final seconds = double.parse((info['format'] as Map)['duration'] as String);
      expect(seconds, closeTo(p.duration.inMicroseconds / 1e6, 0.5),
          reason: '${preset.name}: planned ${p.duration}');
      final types = [for (final s in info['streams'] as List) (s as Map)['codec_type']];
      expect(types, containsAll(['video', 'audio']));

      // Every seam must still show the (red) picture, never a black gap.
      for (var i = 1; i < pieces.length; i++) {
        final seam = pieces[i].start.inMicroseconds / 1e6;
        for (final t in [seam - 0.08, seam + 0.08]) {
          final px = await pixel(out, t);
          expect(px[0] > 200 && px[2] < 60, isTrue, reason: 'red at ${t}s (seam $i): $px');
        }
      }
    }, skip: skip, timeout: const Timeout(Duration(minutes: 4)));
  }
}
