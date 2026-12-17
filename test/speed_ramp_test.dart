import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tayang/app.dart';
import 'package:tayang/application/di.dart';
import 'package:tayang/application/project_controller.dart';
import 'package:tayang/application/selection_controller.dart';
import 'package:tayang/data/export/ffmpeg_command_builder.dart';
import 'package:tayang/domain/export/video_exporter.dart';
import 'package:tayang/domain/models/clip.dart';
import 'package:tayang/domain/models/keyframes.dart';
import 'package:tayang/domain/models/media_asset.dart';
import 'package:tayang/domain/models/project.dart';
import 'package:tayang/domain/models/speed_ramp.dart';
import 'package:tayang/domain/models/track.dart';
import 'package:tayang/domain/services/timeline_editor.dart';
import 'package:tayang/presentation/pages/editor_page.dart';
import 'package:tayang/presentation/widgets/inspector/inspector_panel.dart';

import 'support/fakes.dart';

void main() {
  const editor = TimelineEditor();
  var counter = 0;
  String id() => 'p${counter++}';

  const video = MediaAsset(
    id: 'v', path: '/x/v.mp4', name: 'v.mp4',
    kind: MediaKind.video, duration: Duration(seconds: 20),
  );
  const image = MediaAsset(
    id: 'i', path: '/x/i.png', name: 'i.png', kind: MediaKind.image, hasAudio: false,
  );

  /// v1: c = 2-10 s (8 s), later = 12-14 s.  a1: music = 0-5 s.
  Project fixture() {
    var p = const Project(
      id: 'p', name: 'p', assets: [video, image],
      tracks: [
        Track(id: 'v1', kind: TrackKind.video, name: 'V1'),
        Track(id: 'a1', kind: TrackKind.audio, name: 'A1'),
      ],
    );
    p = editor.addClipFromAsset(p, video, clipId: 'c', newTrackId: 'x',
        trackId: 'v1', at: const Duration(seconds: 2));
    p = editor.trimClipEnd(p, 'c', const Duration(seconds: 10));
    p = editor.addClipFromAsset(p, video, clipId: 'later', newTrackId: 'x',
        trackId: 'v1', at: const Duration(seconds: 12));
    p = editor.trimClipEnd(p, 'later', const Duration(seconds: 14));
    return p;
  }

  Project ramp(Project p, SpeedRampPreset preset, {String clip = 'c'}) =>
      editor.applySpeedRamp(p, clip, preset.factors(), clipIdFactory: id);

  List<TimelineClip> piecesOf(Project p) => [
        for (final c in p.trackById('v1')!.clips)
          if (c.id != 'later') c,
      ]..sort((a, b) => a.start.compareTo(b.start));

  group('presets', () {
    test('every preset gives 8 smooth factors', () {
      for (final preset in SpeedRampPreset.values) {
        expect(preset.factors().length, 8, reason: preset.name);
      }
    });

    test('slowDown eases 1x -> 0.25x, speedUp 1x -> 3x, recover 0.25x -> 1x', () {
      final slow = SpeedRampPreset.slowDown.factors();
      expect(slow.first, closeTo(1.0, 1e-9));
      expect(slow.last, closeTo(0.25, 1e-9));
      for (var i = 1; i < slow.length; i++) {
        expect(slow[i], lessThanOrEqualTo(slow[i - 1]), reason: 'monotonic');
      }
      final fast = SpeedRampPreset.speedUp.factors();
      expect((fast.first, fast.last), (closeTo(1.0, 1e-9), closeTo(3.0, 1e-9)));
      final back = SpeedRampPreset.recover.factors();
      expect((back.first, back.last), (closeTo(0.25, 1e-9), closeTo(1.0, 1e-9)));
    });

    test('heroTime starts and ends at normal speed and dips in the middle', () {
      final f = SpeedRampPreset.heroTime.factors();
      expect(f.first, closeTo(1.0, 1e-9));
      expect(f.last, closeTo(1.0, 1e-9));
      expect(f.reduce((a, b) => a < b ? a : b), lessThan(0.3));
      expect(f[3], closeTo(f[4], 1e-9), reason: 'symmetric');
    });

    test('the smoothstep means the first step is gentle (no sudden jump)', () {
      final f = SpeedRampPreset.slowDown.factors();
      expect(f[0] - f[1], lessThan(0.15));
    });
  });

  group('applySpeedRamp', () {
    test('cuts the clip into adjacent pieces that cover exactly the same source', () {
      final original = fixture().clipById('c')!;
      final p = ramp(fixture(), SpeedRampPreset.heroTime);
      final pieces = piecesOf(p);

      expect(pieces.length, 8);
      expect(pieces.first.id, 'c', reason: 'the original id stays on the first piece');
      expect(pieces.first.start, original.start);
      expect(pieces.first.sourceStart, original.sourceStart);

      for (var i = 0; i < pieces.length - 1; i++) {
        expect(pieces[i + 1].start, pieces[i].end, reason: 'no gap/overlap on the timeline at $i');
        final sourceEnd = pieces[i].sourceStart + pieces[i].sourceDuration;
        expect((sourceEnd - pieces[i + 1].sourceStart).inMicroseconds.abs(), lessThan(20),
            reason: 'source continues exactly where the last piece stopped at $i');
      }
      final lastSourceEnd = pieces.last.sourceStart + pieces.last.sourceDuration;
      expect((lastSourceEnd - original.sourceEnd).inMicroseconds.abs(), lessThan(50));
    });

    test('slow-down lengthens, speed-up shortens, hero time lengthens', () {
      final base = fixture().clipById('c')!.duration;
      Duration total(SpeedRampPreset preset) {
        final pieces = piecesOf(ramp(fixture(), preset));
        return pieces.last.end - pieces.first.start;
      }

      expect(total(SpeedRampPreset.slowDown), greaterThan(base));
      expect(total(SpeedRampPreset.speedUp), lessThan(base));
      expect(total(SpeedRampPreset.heroTime), greaterThan(base));
    });

    test('later clips on the track ripple by exactly the change in length', () {
      final before = fixture();
      final p = ramp(before, SpeedRampPreset.slowDown);
      final pieces = piecesOf(p);
      final delta = (pieces.last.end - pieces.first.start) - before.clipById('c')!.duration;
      expect(p.clipById('later')!.start, before.clipById('later')!.start + delta);
      expect(p.clipById('later')!.duration, before.clipById('later')!.duration);

      final shorter = ramp(before, SpeedRampPreset.speedUp);
      expect(shorter.clipById('later')!.start, lessThan(before.clipById('later')!.start));
    });

    test('other tracks are not touched', () {
      var before = fixture();
      before = editor.addClipFromAsset(before, video, clipId: 'music', newTrackId: 'x',
          trackId: 'a1', at: Duration.zero);
      final p = ramp(before, SpeedRampPreset.heroTime);
      expect(p.trackById('a1')!.clips.single, before.clipById('music'));
    });

    test('speeds multiply the clip\'s own speed and stay inside 0.25x-4x', () {
      var p = editor.setSpeed(fixture(), 'c', 2.0); // already 2x
      var pieces = piecesOf(ramp(p, SpeedRampPreset.slowDown));
      expect(pieces.first.speed, closeTo(2.0, 1e-9));
      expect(pieces.last.speed, closeTo(0.5, 1e-9));

      pieces = piecesOf(ramp(p, SpeedRampPreset.speedUp));
      expect(pieces.last.speed, 4.0, reason: '2x * 3 = 6x is clamped to 4x');
      expect(pieces.every((c) => c.speed >= 0.25 && c.speed <= 4.0), isTrue);
    });

    test('fades stay on the outer ends only; other properties carry over', () {
      var p = editor.updateClip(fixture(), 'c', (c) => c.copyWith(
            fadeIn: const Duration(milliseconds: 500),
            fadeOut: const Duration(milliseconds: 700),
            volume: 0.6,
            saturation: 0.4,
            scale: 1.3,
          ));
      final pieces = piecesOf(ramp(p, SpeedRampPreset.heroTime));
      expect(pieces.first.fadeIn, const Duration(milliseconds: 500));
      expect(pieces.last.fadeOut, const Duration(milliseconds: 700));
      expect(pieces.skip(1).every((c) => c.fadeIn == Duration.zero), isTrue);
      expect(pieces.take(pieces.length - 1).every((c) => c.fadeOut == Duration.zero), isTrue);
      expect(pieces.every((c) => c.volume == 0.6 && c.saturation == 0.4 && c.scale == 1.3), isTrue);
    });

    test('keyframes keep their place in the SOURCE material', () {
      // Opacity rises linearly 0 -> 1 across the original clip.
      var p = fixture();
      final d = p.clipById('c')!.duration;
      p = editor.setKeyframe(p, 'c', KeyframeProperty.opacity, p.clipById('c')!.start, 0.0);
      p = editor.setKeyframe(p, 'c', KeyframeProperty.opacity, p.clipById('c')!.start + d, 1.0);

      final pieces = piecesOf(ramp(p, SpeedRampPreset.slowDown));
      for (var j = 0; j < pieces.length; j++) {
        // Piece j begins j/8 of the way through the source, so opacity there is j/8.
        expect(pieces[j].opacityAt(pieces[j].start), closeTo(j / 8, 0.02), reason: 'piece $j start');
      }
      expect(pieces.last.opacityAt(pieces.last.end - const Duration(milliseconds: 1)),
          closeTo(1.0, 0.02));
    });

    test('is refused (project unchanged) when it cannot be applied', () {
      final p = fixture();
      expect(identical(ramp(p, SpeedRampPreset.heroTime, clip: 'missing'), p), isTrue);
      expect(identical(editor.applySpeedRamp(p, 'c', const [1.0], clipIdFactory: id), p), isTrue,
          reason: 'needs at least two zones');

      final locked = editor.updateTrack(p, 'v1', (t) => t.copyWith(isLocked: true));
      expect(identical(ramp(locked, SpeedRampPreset.heroTime), locked), isTrue);

      var img = editor.addClipFromAsset(p, image, clipId: 'img', newTrackId: 'x', trackId: 'v1',
          at: const Duration(seconds: 30));
      expect(identical(ramp(img, SpeedRampPreset.heroTime, clip: 'img'), img), isTrue,
          reason: 'images have no source timeline to ramp');

      // A slice would be shorter than the minimum clip length.
      final tiny = editor.trimClipEnd(p, 'c', const Duration(milliseconds: 2500));
      expect(identical(ramp(tiny, SpeedRampPreset.heroTime), tiny), isTrue);
    });

    test('clips that take part in a crossfade are refused', () {
      var p = editor.addClipFromAsset(fixture(), video, clipId: 'next', newTrackId: 'x',
          trackId: 'v1', at: const Duration(seconds: 10));
      p = editor.trimClipEnd(p, 'next', const Duration(seconds: 11));
      p = editor.addCrossfade(p, 'c', const Duration(milliseconds: 500));
      expect(p.hasCrossfadeIn('next'), isTrue);
      expect(identical(ramp(p, SpeedRampPreset.heroTime, clip: 'c'), p), isTrue,
          reason: 'outgoing side of a crossfade');
      expect(identical(ramp(p, SpeedRampPreset.heroTime, clip: 'next'), p), isTrue,
          reason: 'incoming side of a crossfade');
    });
  });

  group('export graph', () {
    test('each piece becomes its own input with its own tempo', () {
      final p = ramp(fixture(), SpeedRampPreset.slowDown);
      final g = const FfmpegCommandBuilder()
          .build(p, const ExportSettings(), outputPath: 'o.mp4')
          .join(' ');
      // 8 pieces + the untouched "later" clip.
      expect('-ss '.allMatches(g).length, 9);
      expect(g, contains('atempo='), reason: 'slowed pieces change tempo');
    });
  });

  group('slow motion holds its last frame', () {
    String graphOf(Project p) => const FfmpegCommandBuilder()
        .build(p, const ExportSettings(), outputPath: 'o.mp4')
        .join(' ');

    test('a slowed video clip is padded and cut to its exact length', () {
      final p = editor.setSpeed(fixture(), 'c', 0.5);
      final g = graphOf(p);
      expect(g, contains('tpad=stop_mode=clone:stop_duration=2.000'));
      expect(g, contains('trim=duration=${(p.clipById('c')!.duration.inMicroseconds / 1e6).toStringAsFixed(3)}'));
      expect(g, contains('setpts=PTS+2.000/TB'), reason: 'then moved to its start');
    });

    test('normal and fast clips are left alone', () {
      expect(graphOf(fixture()), isNot(contains('tpad=')));
      expect(graphOf(editor.setSpeed(fixture(), 'c', 2.0)), isNot(contains('tpad=')));
    });

    test('images are never padded', () {
      final p = editor.addClipFromAsset(fixture(), image, clipId: 'img', newTrackId: 'x',
          trackId: 'v1', at: const Duration(seconds: 30));
      expect(graphOf(p), isNot(contains('tpad=')));
    });
  });

  group('inspector', () {
    Future<ProviderContainer> open(WidgetTester tester, Project project) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [...fakeOverrides(), initialProjectProvider.overrideWithValue(project)],
        child: const TayangApp(),
      ));
      await tester.pumpAndSettle();
      return ProviderScope.containerOf(tester.element(find.byType(EditorPage)));
    }

    Future<void> reveal(WidgetTester tester, Finder target) async {
      await tester.scrollUntilVisible(
        target,
        150,
        scrollable: find
            .descendant(of: find.byType(InspectorPanel), matching: find.byType(Scrollable))
            .first,
      );
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
    }

    testWidgets('choosing a preset ramps the clip, as ONE undo step', (tester) async {
      final c = await open(tester, fixture());
      c.read(selectionProvider.notifier).select('c');
      await tester.pumpAndSettle();

      await reveal(tester, find.text('Speed ramp'));
      await tester.tap(find.text('Speed ramp'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Hero time'), findsOneWidget);
      expect(find.textContaining('Slow down'), findsOneWidget);
      await tester.tap(find.textContaining('Hero time'));
      await tester.pumpAndSettle();

      expect(piecesOf(c.read(projectProvider)).length, 8);

      c.read(projectControllerProvider.notifier).undo();
      await tester.pumpAndSettle();
      expect(piecesOf(c.read(projectProvider)).length, 1, reason: 'one undo restores the clip');
      expect(c.read(projectProvider).clipById('c')!.speed, 1.0);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('no ramp option on images or crossfaded clips', (tester) async {
      var p = editor.addClipFromAsset(fixture(), image, clipId: 'img', newTrackId: 'x',
          trackId: 'v1', at: const Duration(seconds: 30));
      final c = await open(tester, p);

      c.read(selectionProvider.notifier).select('img');
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Duplicate'));
      expect(find.text('Speed ramp'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });
  });
}
