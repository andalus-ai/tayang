import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tayang/data/export/process_video_exporter.dart';
import 'package:tayang/domain/export/video_exporter.dart';
import 'package:tayang/domain/models/media_asset.dart';
import 'package:tayang/domain/models/project.dart';
import 'package:tayang/domain/models/track.dart';
import 'package:tayang/domain/models/transition_type.dart';
import 'package:tayang/domain/services/timeline_editor.dart';

/// Real FFmpeg, real pixels: red (0-4 s) crossfades into blue (2-6 s). At t=3 s the
/// transition is exactly half done, so each style has a known picture. Output 320x180.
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
  late String bluePath;

  Future<String> solid(String color) async {
    final path = '${dir.path}/$color.mp4';
    final r = await Process.run('ffmpeg', [
      '-loglevel', 'error', '-y',
      '-f', 'lavfi', '-i', 'color=c=$color:s=320x180:r=15:d=6',
      '-c:v', 'libx264', '-crf', '14', '-pix_fmt', 'yuv420p', path,
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    return path;
  }

  setUpAll(() async {
    if (!available) return;
    dir = await Directory.systemTemp.createTemp('tayang_tr_');
    redPath = await solid('red');
    bluePath = await solid('blue');
  });

  tearDownAll(() async {
    if (available) await dir.delete(recursive: true);
  });

  Future<String> render(TransitionType type) async {
    final red = MediaAsset(id: 'r', path: redPath, name: 'r', kind: MediaKind.video,
        duration: const Duration(seconds: 4), hasAudio: false);
    final blue = MediaAsset(id: 'b', path: bluePath, name: 'b', kind: MediaKind.video,
        duration: const Duration(seconds: 4), hasAudio: false);
    var p = Project(
      id: 'p', name: 't', assets: [red, blue],
      tracks: const [Track(id: 'v', kind: TrackKind.video, name: 'V')],
    );
    p = editor.addClipFromAsset(p, red, clipId: 'a', newTrackId: 'x');
    p = editor.addClipFromAsset(p, blue, clipId: 'b', newTrackId: 'x');
    p = editor.addCrossfade(p, 'a', const Duration(seconds: 2));
    p = editor.updateClip(p, 'b', (c) => c.copyWith(transition: type));
    expect(p.clipById('b')!.start, const Duration(seconds: 2));

    final out = '${dir.path}/${type.name}.mp4';
    final events = await ProcessVideoExporter()
        .export(p, const ExportSettings(height: 180, fps: 15, quality: ExportQuality.draft),
            outputPath: out)
        .toList();
    expect(events.last, isA<ExportDone>(),
        reason: events.last is ExportFailed ? (events.last as ExportFailed).message : null);
    return out;
  }

  Future<List<int>> pixel(String video, double at, int x, int y) async {
    final r = await Process.run(
      'ffmpeg',
      ['-loglevel', 'error', '-ss', '$at', '-i', video, '-frames:v', '1',
       '-vf', 'crop=1:1:$x:$y,format=rgb24', '-f', 'rawvideo', '-'],
      stdoutEncoding: null,
    );
    final bytes = r.stdout as List<int>;
    expect(bytes.length, 3, reason: 'no frame at ${at}s');
    return bytes;
  }

  void expectRed(List<int> px, String where) =>
      expect(px[0] > 200 && px[2] < 60, isTrue, reason: '$where should be red, got $px');
  void expectBlue(List<int> px, String where) =>
      expect(px[2] > 200 && px[0] < 60, isTrue, reason: '$where should be blue, got $px');

  final skip = available ? false : 'ffmpeg not installed';
  const timeout = Timeout(Duration(minutes: 4));

  for (final type in TransitionType.values) {
    test('${type.name}: red before, blue after the overlap', () async {
      final out = await render(type);
      expectRed(await pixel(out, 1.0, 160, 90), 'centre at 1 s');
      expectBlue(await pixel(out, 5.0, 160, 90), 'centre at 5 s');
      expectBlue(await pixel(out, 5.0, 10, 10), 'corner at 5 s');
    }, skip: skip, timeout: timeout);
  }

  // At t = 3 s the 2 s transition is 50% done.
  test('wipeRight reveals blue from the left', () async {
    final out = await render(TransitionType.wipeRight);
    expectBlue(await pixel(out, 3.0, 40, 90), 'left');
    expectRed(await pixel(out, 3.0, 280, 90), 'right');
  }, skip: skip, timeout: timeout);

  test('wipeLeft reveals blue from the right', () async {
    final out = await render(TransitionType.wipeLeft);
    expectBlue(await pixel(out, 3.0, 280, 90), 'right');
    expectRed(await pixel(out, 3.0, 40, 90), 'left');
  }, skip: skip, timeout: timeout);

  test('wipeDown reveals blue from the top', () async {
    final out = await render(TransitionType.wipeDown);
    expectBlue(await pixel(out, 3.0, 160, 15), 'top');
    expectRed(await pixel(out, 3.0, 160, 165), 'bottom');
  }, skip: skip, timeout: timeout);

  test('wipeUp reveals blue from the bottom', () async {
    final out = await render(TransitionType.wipeUp);
    expectBlue(await pixel(out, 3.0, 160, 165), 'bottom');
    expectRed(await pixel(out, 3.0, 160, 15), 'top');
  }, skip: skip, timeout: timeout);

  test('circle opens from the centre', () async {
    final out = await render(TransitionType.circle);
    expectBlue(await pixel(out, 3.0, 160, 90), 'centre');
    expectRed(await pixel(out, 3.0, 4, 4), 'corner');
  }, skip: skip, timeout: timeout);

  test('slideLeft: the new clip enters from the right', () async {
    final out = await render(TransitionType.slideLeft);
    expectBlue(await pixel(out, 3.0, 280, 90), 'right half is the sliding clip');
    expectRed(await pixel(out, 3.0, 40, 90), 'left half is still the old clip');
  }, skip: skip, timeout: timeout);

  test('slideRight: the new clip enters from the left', () async {
    final out = await render(TransitionType.slideRight);
    expectBlue(await pixel(out, 3.0, 40, 90), 'left half is the sliding clip');
    expectRed(await pixel(out, 3.0, 280, 90), 'right half is still the old clip');
  }, skip: skip, timeout: timeout);

  test('a plain fade is a 50/50 mix at the midpoint', () async {
    final out = await render(TransitionType.fade);
    final mid = await pixel(out, 3.0, 160, 90);
    expect(mid[0], inInclusiveRange(80, 180), reason: 'red fading out: $mid');
    expect(mid[2], inInclusiveRange(80, 180), reason: 'blue fading in: $mid');
  }, skip: skip, timeout: timeout);
}
