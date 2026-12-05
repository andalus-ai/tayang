import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:tayang/data/export/process_video_exporter.dart';
import 'package:tayang/domain/export/video_exporter.dart';
import 'package:tayang/domain/models/clip.dart';
import 'package:tayang/domain/models/media_asset.dart';
import 'package:tayang/domain/models/project.dart';
import 'package:tayang/domain/models/subtitle_style.dart';
import 'package:tayang/domain/models/track.dart';
import 'package:tayang/domain/services/timeline_editor.dart';

/// Real FFmpeg: white text on a WHITE picture is invisible unless it has an outline
/// or a box, so the darkest pixel in the frame tells us the style rendered.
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
  late String whitePath;

  setUpAll(() async {
    if (!available) return;
    dir = await Directory.systemTemp.createTemp('tayang_sub_');
    whitePath = '${dir.path}/white.mp4';
    final r = await Process.run('ffmpeg', [
      '-loglevel', 'error', '-y',
      '-f', 'lavfi', '-i', 'color=c=white:s=320x180:r=15:d=6',
      '-c:v', 'libx264', '-crf', '14', '-pix_fmt', 'yuv420p', whitePath,
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
  });

  tearDownAll(() async {
    if (available) await dir.delete(recursive: true);
  });

  /// Darkest luma in the frame at 1 s after exporting white text with [change].
  Future<int> darkest(TextOverlay Function(TextOverlay) change, String name,
      {int height = 180}) async {
    final a = MediaAsset(
      id: 'a', path: whitePath, name: 'a', kind: MediaKind.video,
      duration: const Duration(seconds: 3), hasAudio: false,
    );
    var p = Project(
      id: 'p', name: 's', assets: [a],
      tracks: const [
        Track(id: 'txt', kind: TrackKind.text, name: 'T'),
        Track(id: 'v', kind: TrackKind.video, name: 'V'),
      ],
    );
    p = editor.addClipFromAsset(p, a, clipId: 'bg', newTrackId: 'x', trackId: 'v');
    p = editor.addTextClip(p, clipId: 't', newTrackId: 'x', at: Duration.zero);
    p = editor.updateClip(p, 't', (c) => c.copyWith(
        text: change(c.text!.copyWith(content: 'MMMM', fontSize: 160, y: 0.5))));

    final out = '${dir.path}/$name.mp4';
    final events = await ProcessVideoExporter(
      fontProvider: () async => File('assets/fonts/DejaVuSans.ttf').absolute.path,
    )
        .export(p, ExportSettings(height: height, fps: 15, quality: ExportQuality.draft),
            outputPath: out)
        .toList();
    expect(events.last, isA<ExportDone>(),
        reason: events.last is ExportFailed ? (events.last as ExportFailed).message : null);

    final r = await Process.run(
      'ffmpeg',
      ['-loglevel', 'error', '-ss', '1', '-i', out, '-frames:v', '1',
       '-vf', 'format=gray', '-f', 'rawvideo', '-'],
      stdoutEncoding: null,
    );
    return (r.stdout as List<int>).reduce(math.min);
  }

  final skip = available ? false : 'ffmpeg not installed';
  const timeout = Timeout(Duration(minutes: 3));

  test('white text on white is invisible without a style', () async {
    expect(await darkest((t) => t, 'plain'), greaterThan(235));
  }, skip: skip, timeout: timeout);

  test('an outline makes it visible (dark border pixels appear)', () async {
    expect(await darkest((t) => t.copyWith(outline: 8.0), 'outline'), lessThan(90));
  }, skip: skip, timeout: timeout);

  test('a background box makes it visible (dark box pixels appear)', () async {
    expect(await darkest((t) => t.copyWith(box: true, boxOpacity: 0.8), 'box'), lessThan(110));
  }, skip: skip, timeout: timeout);

  test('a fainter box is lighter than a strong one', () async {
    final strong = await darkest((t) => t.copyWith(box: true, boxOpacity: 0.9), 'box_strong');
    final faint = await darkest((t) => t.copyWith(box: true, boxOpacity: 0.3), 'box_faint');
    expect(faint, greaterThan(strong + 40));
  }, skip: skip, timeout: timeout);

  // Presets are authored for a 1080p canvas: a 3 px outline is only 0.5 px at 180p,
  // so check them at 540p (1.5 px).
  test('the Classic preset renders a visible outline', () async {
    expect(await darkest(SubtitlePreset.classic.apply, 'classic', height: 540), lessThan(130));
  }, skip: skip, timeout: timeout);

  test('the Boxed preset renders a visible box', () async {
    expect(await darkest(SubtitlePreset.boxed.apply, 'boxed', height: 540), lessThan(130));
  }, skip: skip, timeout: timeout);

  test('the Yellow preset renders a visible outline', () async {
    expect(await darkest(SubtitlePreset.yellow.apply, 'yellow', height: 540), lessThan(130));
  }, skip: skip, timeout: timeout);

  test('outlines scale with the export height (sub-pixel at 180p stays invisible)', () async {
    expect(await darkest(SubtitlePreset.classic.apply, 'classic_small'), greaterThan(200));
  }, skip: skip, timeout: timeout);
}
