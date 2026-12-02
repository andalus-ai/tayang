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
import 'package:tayang/domain/models/track.dart';
import 'package:tayang/domain/services/timeline_editor.dart';
import 'package:tayang/presentation/pages/editor_page.dart';
import 'package:tayang/presentation/widgets/inspector/inspector_panel.dart';

import 'support/fakes.dart';

void main() {
  const editor = TimelineEditor();
  const withSound = MediaAsset(
    id: 'v', path: '/x/v.mp4', name: 'v.mp4',
    kind: MediaKind.video, duration: Duration(seconds: 10),
  );
  const silent = MediaAsset(
    id: 's', path: '/x/s.mp4', name: 's.mp4',
    kind: MediaKind.video, duration: Duration(seconds: 10), hasAudio: false,
  );

  /// Tracks: v1 (video), a1 (audio). cv = 0-4 s with sound, cs = 5-9 s silent.
  Project fixture() {
    var p = const Project(
      id: 'p', name: 'p', assets: [withSound, silent],
      tracks: [
        Track(id: 'v1', kind: TrackKind.video, name: 'V1'),
        Track(id: 'a1', kind: TrackKind.audio, name: 'A1'),
      ],
    );
    p = editor.addClipFromAsset(p, withSound, clipId: 'cv', newTrackId: 'x', trackId: 'v1');
    p = editor.trimClipEnd(p, 'cv', const Duration(seconds: 4));
    p = editor.addClipFromAsset(p, silent, clipId: 'cs', newTrackId: 'x',
        trackId: 'v1', at: const Duration(seconds: 5));
    return editor.trimClipEnd(p, 'cs', const Duration(seconds: 9));
  }

  Project detach(Project p, String id, {String audioId = 'ca', String trackId = 'ta'}) =>
      editor.detachAudio(p, id, newClipId: audioId, newTrackId: trackId);

  String graph(Project p, {ExportSettings settings = const ExportSettings()}) =>
      const FfmpegCommandBuilder().build(p, settings, outputPath: 'o.mp4').join(' ');

  group('model', () {
    test('clip mute and track volume survive JSON; old files load with defaults', () {
      final p = editor.updateClip(fixture(), 'cv', (c) => c.copyWith(muted: true));
      expect(TimelineClip.fromJson(p.clipById('cv')!.toJson()).muted, isTrue);
      expect(TimelineClip.fromJson(p.clipById('cv')!.toJson()..remove('muted')).muted, isFalse);

      final t = p.tracks.first.copyWith(volume: 0.4);
      expect(Track.fromJson(t.toJson()).volume, 0.4);
      expect(Track.fromJson(t.toJson()..remove('volume')).volume, 1.0);
    });

    test('equality and copyWith see the new fields', () {
      final c = fixture().clipById('cv')!;
      expect(c.copyWith(muted: true), isNot(c));
      expect(c.copyWith(muted: true).hashCode, isNot(c.hashCode));
    });
  });

  group('detach audio', () {
    test('creates an audio clip with the same timing and mutes the video clip', () {
      var p = fixture();
      p = editor.updateClip(p, 'cv', (c) => c.copyWith(volume: 0.7, speed: 1.0));
      final q = detach(p, 'cv');

      final audio = q.clipById('ca')!;
      expect(audio.kind, ClipKind.audio);
      expect(audio.assetId, 'v');
      expect(audio.start, Duration.zero);
      expect(audio.duration, const Duration(seconds: 4));
      expect(audio.volume, 0.7);
      expect(q.trackOfClip('ca')!.id, 'a1', reason: 'uses the existing audio track');
      expect(q.clipById('cv')!.muted, isTrue);
      expect(q.tracks.length, 2, reason: 'no extra track needed');
    });

    test('keeps the source offset and speed so the sound stays in sync', () {
      var p = fixture();
      p = editor.trimClipStart(p, 'cv', const Duration(seconds: 1)); // in-point moves to 1 s
      p = editor.setSpeed(p, 'cv', 2.0);
      final video = p.clipById('cv')!;
      final audio = detach(p, 'cv').clipById('ca')!;
      expect(audio.sourceStart, video.sourceStart);
      expect(audio.speed, 2.0);
      expect(audio.start, video.start);
      expect(audio.duration, video.duration);
    });

    test('copies fades and volume keyframes', () {
      var p = fixture();
      p = editor.updateClip(p, 'cv', (c) => c.copyWith(fadeIn: const Duration(seconds: 1)));
      p = editor.setKeyframe(p, 'cv', KeyframeProperty.volume, Duration.zero, 0.2);
      final audio = detach(p, 'cv').clipById('ca')!;
      expect(audio.fadeIn, const Duration(seconds: 1));
      expect(audio.volumeKeys.points.length, 1);
    });

    test('a crossfade into the next clip becomes an audio fade-out', () {
      var p = editor.addClipFromAsset(fixture(), withSound,
          clipId: 'cv2', newTrackId: 'x', trackId: 'v1', at: const Duration(seconds: 10));
      p = editor.trimClipEnd(p, 'cv2', const Duration(seconds: 14));
      p = editor.addClipFromAsset(p, withSound, clipId: 'first', newTrackId: 'x', trackId: 'v1',
          at: const Duration(seconds: 20));
      p = editor.trimClipEnd(p, 'first', const Duration(seconds: 24));
      p = editor.addClipFromAsset(p, withSound, clipId: 'second', newTrackId: 'x', trackId: 'v1');
      // Make first/second adjacent and crossfade them.
      p = editor.moveClip(p, 'second', p.clipById('first')!.end);
      p = editor.addCrossfade(p, 'first', const Duration(seconds: 1));
      final overlap = p.crossfadeOutOf(p.clipById('first')!);
      expect(overlap, greaterThan(Duration.zero));

      final audio = detach(p, 'first').clipById('ca')!;
      expect(audio.fadeOut, overlap);
    });

    test('overlapping detached clips go to a new audio track', () {
      var p = detach(fixture(), 'cv'); // occupies a1 at 0-4 s
      p = editor.addClipFromAsset(p, withSound, clipId: 'over', newTrackId: 'x',
          trackId: 'v2', at: const Duration(seconds: 1)); // creates a video track? (none) -> v1 fallback
      final overlapping = p.clipById('over')!;
      final q = detach(p, overlapping.id, audioId: 'ca2', trackId: 'ta2');
      expect(q.trackOfClip('ca2'), isNotNull);
      final audioTracks = q.tracks.where((t) => t.kind == TrackKind.audio).toList();
      for (final t in audioTracks) {
        final clips = [...t.clips]..sort((a, b) => a.start.compareTo(b.start));
        for (var i = 1; i < clips.length; i++) {
          expect(clips[i].start >= clips[i - 1].end, isTrue, reason: 'no overlap inside ${t.id}');
        }
      }
    });

    test('nothing to detach: silent media, audio clips, already muted, locked track', () {
      final p = fixture();
      expect(identical(detach(p, 'cs'), p), isTrue, reason: 'asset has no audio');
      final detached = detach(p, 'cv');
      expect(identical(detach(detached, 'ca', audioId: 'x', trackId: 'y'), detached), isTrue,
          reason: 'already an audio clip');
      expect(identical(detach(detached, 'cv', audioId: 'x', trackId: 'y'), detached), isTrue,
          reason: 'already muted');
      final locked = editor.updateTrack(p, 'v1', (t) => t.copyWith(isLocked: true));
      expect(identical(detach(locked, 'cv'), locked), isTrue);
      expect(identical(detach(p, 'missing'), p), isTrue);
    });
  });

  group('export graph', () {
    test('a muted clip contributes no audio input', () {
      final p = editor.updateClip(fixture(), 'cv', (c) => c.copyWith(muted: true));
      final g = graph(p);
      expect(g, isNot(contains('[0:a]')));
      expect(g, contains('-an'));
    });

    test('detached audio is mixed from the audio clip while the video is muted', () {
      final g = graph(detach(fixture(), 'cv'));
      expect(g, contains(':a]'), reason: 'the audio clip is an input');
      expect(g, isNot(contains('-an')));
      expect(g, contains('[aout]'));
    });

    test('track volume multiplies the clip volume (static and keyframed)', () {
      var p = editor.updateClip(fixture(), 'cv', (c) => c.copyWith(volume: 0.8));
      p = editor.updateTrack(p, 'v1', (t) => t.copyWith(volume: 0.5));
      expect(graph(p), contains('volume=0.400'));

      p = editor.setKeyframe(p, 'cv', KeyframeProperty.volume, Duration.zero, 1.0);
      expect(graph(p), contains("volume='("));
      expect(graph(p), contains(")*0.500':eval=frame"));
    });

    test('loudness normalisation is opt-in and maps the normalised stream', () {
      final plain = graph(fixture());
      expect(plain, isNot(contains('loudnorm')));
      expect(plain, contains('-map [aout]'));

      final normalised = graph(fixture(), settings: const ExportSettings(normalizeAudio: true));
      expect(normalised, contains('loudnorm=I=-16:TP=-1.5:LRA=11'));
      expect(normalised, contains('aresample=44100[anorm]'));
      expect(normalised, contains('-map [anorm]'));
    });

    test('normalisation does nothing when there is no audio at all', () {
      final p = fixture().copyWith(
        tracks: [fixture().tracks.first.copyWith(isMuted: true), fixture().tracks.last],
      );
      final g = graph(p, settings: const ExportSettings(normalizeAudio: true));
      expect(g, isNot(contains('loudnorm')));
      expect(g, contains('-an'));
    });
  });

  group('inspector and track menu', () {
    Future<ProviderContainer> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [...fakeOverrides(), initialProjectProvider.overrideWithValue(fixture())],
        child: const TayangApp(),
      ));
      await tester.pumpAndSettle();
      return ProviderScope.containerOf(tester.element(find.byType(EditorPage)));
    }

    Future<void> reveal(WidgetTester tester, Finder target) async {
      await tester.scrollUntilVisible(
        target,
        150,
        scrollable: find.descendant(
            of: find.byType(InspectorPanel), matching: find.byType(Scrollable)),
      );
      // scrollUntilVisible stops as soon as the widget is partly visible; bring it
      // fully into view so a tap at its centre can't land outside the viewport.
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
    }

    testWidgets('Detach audio splits the sound onto an audio track, as ONE undo step', (tester) async {
      final c = await open(tester);
      c.read(selectionProvider.notifier).select('cv');
      await tester.pumpAndSettle();

      await reveal(tester, find.text('Detach audio'));
      await tester.tap(find.text('Detach audio'));
      await tester.pumpAndSettle();

      var p = c.read(projectProvider);
      expect(p.tracks.last.clips.length, 1, reason: 'one audio clip on the audio track');
      expect(p.clipById('cv')!.muted, isTrue);
      expect(c.read(selectionProvider), p.tracks.last.clips.single.id,
          reason: 'the new audio clip is selected');

      c.read(projectControllerProvider.notifier).undo();
      await tester.pumpAndSettle();
      p = c.read(projectProvider);
      expect(p.tracks.last.clips, isEmpty);
      expect(p.clipById('cv')!.muted, isFalse);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('no Detach button for silent media', (tester) async {
      final c = await open(tester);
      c.read(selectionProvider.notifier).select('cs');
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Duplicate'));
      expect(find.text('Detach audio'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('Mute clip toggles the clip', (tester) async {
      final c = await open(tester);
      c.read(selectionProvider.notifier).select('cv');
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Mute clip'));

      await tester.tap(find.text('Mute clip'));
      await tester.pumpAndSettle();
      expect(c.read(projectProvider).clipById('cv')!.muted, isTrue);
      await tester.tap(find.text('Mute clip'));
      await tester.pumpAndSettle();
      expect(c.read(projectProvider).clipById('cv')!.muted, isFalse);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('track menu opens a volume dialog; release commits one undo step', (tester) async {
      final c = await open(tester);
      await tester.tap(find.byTooltip('Track options').last); // the audio track
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Track volume (100%)'));
      await tester.pumpAndSettle();
      expect(find.text('A1 volume'), findsOneWidget);

      // The timeline also has a (zoom) slider: use the one inside the dialog.
      final slider = find.descendant(of: find.byType(AlertDialog), matching: find.byType(Slider));
      await tester.drag(slider, const Offset(-100, 0));
      await tester.pumpAndSettle();
      final volume = c.read(projectProvider).trackById('a1')!.volume;
      expect(volume, lessThan(1.0));

      c.read(projectControllerProvider.notifier).undo();
      await tester.pumpAndSettle();
      expect(c.read(projectProvider).trackById('a1')!.volume, 1.0);

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('A1 volume'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('the export dialog offers loudness normalisation', (tester) async {
      await open(tester);
      await tester.tap(find.text('Export'));
      await tester.pumpAndSettle();
      expect(find.text('Normalize loudness'), findsOneWidget);
      await tester.tap(find.text('Normalize loudness'));
      await tester.pumpAndSettle();
      final tile = tester.widget<SwitchListTile>(
          find.widgetWithText(SwitchListTile, 'Normalize loudness'));
      expect(tile.value, isTrue);
      await tester.pump(const Duration(seconds: 3));
    });
  });
}
