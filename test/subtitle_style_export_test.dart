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
import 'package:tayang/domain/models/project.dart';
import 'package:tayang/domain/models/subtitle_style.dart';
import 'package:tayang/domain/models/track.dart';
import 'package:tayang/domain/services/subtitle_parser.dart';
import 'package:tayang/domain/services/subtitle_writer.dart';
import 'package:tayang/domain/services/timeline_editor.dart';
import 'package:tayang/presentation/pages/editor_page.dart';
import 'package:tayang/presentation/widgets/inspector/inspector_panel.dart';
import 'package:tayang/presentation/widgets/preview/subtitle_text.dart';

import 'support/fakes.dart';

void main() {
  const editor = TimelineEditor();
  var counter = 0;
  String id() => 'c${counter++}';

  const cues = [
    SubtitleCue(Duration(seconds: 1), Duration(seconds: 3, milliseconds: 500), 'Hello there'),
    SubtitleCue(Duration(seconds: 5), Duration(seconds: 7), 'Second\nline'),
  ];

  /// A project with a video track and a "Subtitles" text track holding [cues].
  Project withSubtitles() => editor.addSubtitles(
        const Project(
          id: 'p', name: 'My Film',
          tracks: [Track(id: 'v1', kind: TrackKind.video, name: 'V1')],
        ),
        cues,
        trackId: 'sub',
        clipIdFactory: id,
      );

  String graph(Project p, {int height = 1080}) => const FfmpegCommandBuilder()
      .build(p, ExportSettings(height: height), outputPath: 'o.mp4')
      .join(' ');

  group('TextOverlay', () {
    test('outline and box survive JSON; old files load as plain text', () {
      const t = TextOverlay(content: 'x', outline: 4.0, box: true, boxOpacity: 0.3);
      expect(TextOverlay.fromJson(t.toJson()), t);
      final old = t.toJson()
        ..remove('outline')
        ..remove('box')
        ..remove('boxOpacity');
      final plain = TextOverlay.fromJson(old);
      expect((plain.outline, plain.box, plain.boxOpacity), (0.0, false, 0.6));
    });

    test('equality and hash notice the new fields', () {
      const base = TextOverlay();
      expect(base.copyWith(outline: 2), isNot(base));
      expect(base.copyWith(box: true), isNot(base));
      expect(base.copyWith(boxOpacity: 0.9).hashCode, isNot(base.hashCode));
    });
  });

  group('presets', () {
    const base = TextOverlay(content: 'Keep me', fontSize: 77, x: 0.3, y: 0.6);

    test('every preset keeps the words, size and position', () {
      for (final preset in SubtitlePreset.values) {
        final t = preset.apply(base);
        expect((t.content, t.fontSize, t.x, t.y), ('Keep me', 77.0, 0.3, 0.6), reason: preset.name);
      }
    });

    test('looks differ as advertised', () {
      expect(SubtitlePreset.classic.apply(base).outline, greaterThan(0));
      expect(SubtitlePreset.classic.apply(base).box, isFalse);
      expect(SubtitlePreset.boxed.apply(base).box, isTrue);
      expect(SubtitlePreset.boxed.apply(base).outline, 0);
      expect(SubtitlePreset.yellow.apply(base).color, 0xFFFFE066);
      final plain = SubtitlePreset.plain.apply(SubtitlePreset.boxed.apply(base));
      expect((plain.box, plain.outline), (false, 0.0), reason: 'plain clears a previous style');
    });
  });

  group('restyleTextTrack', () {
    test('restyles every clip of the text track and nothing else', () {
      final p = editor.restyleTextTrack(withSubtitles(), 'sub', SubtitlePreset.boxed.apply);
      for (final c in p.trackById('sub')!.clips) {
        expect(c.text!.box, isTrue);
      }
      expect(p.trackById('v1')!.clips, isEmpty);
    });

    test('ignores video tracks, unknown tracks and locked tracks', () {
      final p = withSubtitles();
      expect(identical(editor.restyleTextTrack(p, 'v1', (t) => t), p), isTrue);
      expect(identical(editor.restyleTextTrack(p, 'nope', (t) => t), p), isTrue);
      final locked = editor.updateTrack(p, 'sub', (t) => t.copyWith(isLocked: true));
      expect(identical(editor.restyleTextTrack(locked, 'sub', (t) => t), locked), isTrue);
    });
  });

  group('export graph (drawtext)', () {
    test('plain text has no border or box', () {
      final g = graph(withSubtitles());
      expect(g, contains('drawtext='));
      expect(g, isNot(contains('borderw')));
      expect(g, isNot(contains('box=1')));
    });

    test('outline adds a black border scaled to the export height', () {
      final p = editor.restyleTextTrack(
          withSubtitles(), 'sub', (t) => t.copyWith(outline: 3.0));
      expect(graph(p), contains(':borderw=3.000:bordercolor=black'));
      expect(graph(p, height: 540), contains(':borderw=1.500:bordercolor=black'),
          reason: 'half the canvas height = half the border');
    });

    test('box adds a translucent black box with padding from the font size', () {
      final p = editor.restyleTextTrack(withSubtitles(), 'sub', SubtitlePreset.boxed.apply);
      expect(graph(p), contains(':box=1:boxcolor=black@0.650:boxborderw=13.500'));
      // 54 px font * 0.25 = 13.5 px at 1080p.
    });

    test('multi-line text keeps its real newline for drawtext', () {
      expect(graph(withSubtitles()), contains('Second\nline'));
    });
  });

  group('SubtitleWriter', () {
    test('cuesOfTrack is time-ordered, trimmed, and skips blank text and other tracks', () {
      var p = withSubtitles();
      p = editor.addTextClip(p, clipId: 'blank', newTrackId: 'x', at: const Duration(seconds: 20));
      p = editor.updateClip(p, 'blank', (c) => c.copyWith(text: c.text!.copyWith(content: '   ')));
      final out = SubtitleWriter.cuesOfTrack(p, 'sub');
      expect(out.map((c) => c.text), ['Hello there', 'Second\nline']);
      expect(SubtitleWriter.cuesOfTrack(p, 'v1'), isEmpty, reason: 'not a text track');
      expect(SubtitleWriter.cuesOfTrack(p, 'missing'), isEmpty);
    });

    test('SRT is numbered, comma-separated and blank-line terminated', () {
      expect(SubtitleWriter.toSrt(cues), '''
1
00:00:01,000 --> 00:00:03,500
Hello there

2
00:00:05,000 --> 00:00:07,000
Second
line

''');
    });

    test('VTT has the header and dot-separated times', () {
      expect(SubtitleWriter.toVtt(cues), '''
WEBVTT

00:00:01.000 --> 00:00:03.500
Hello there

00:00:05.000 --> 00:00:07.000
Second
line

''');
    });

    test('times over an hour use the hours field', () {
      final srt = SubtitleWriter.toSrt(const [
        SubtitleCue(Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 45),
            Duration(hours: 1, minutes: 2, seconds: 5), 'late'),
      ]);
      expect(srt, contains('01:02:03,045 --> 01:02:05,000'));
    });

    test('what we export, we can import back (SRT and VTT)', () {
      for (final text in [SubtitleWriter.toSrt(cues), SubtitleWriter.toVtt(cues)]) {
        expect(SubtitleParser.parse(text), cues);
      }
    });

    test('import -> timeline -> export reproduces the original file', () {
      const original = '''
1
00:00:01,000 --> 00:00:02,500
One

2
00:00:03,000 --> 00:00:04,000
Two
lines

''';
      final project = editor.addSubtitles(
        const Project(id: 'p', name: 'p', tracks: [Track(id: 'v', kind: TrackKind.video, name: 'V')]),
        SubtitleParser.parse(original),
        trackId: 'sub',
        clipIdFactory: id,
      );
      expect(SubtitleWriter.toSrt(SubtitleWriter.cuesOfTrack(project, 'sub')), original);
    });
  });

  group('preview text', () {
    Widget host(TextOverlay t) => MaterialApp(
          home: Scaffold(body: Center(child: SubtitleText(text: t, scale: 1.0))),
        );

    testWidgets('plain text is one Text with a readability shadow', (tester) async {
      await tester.pumpWidget(host(const TextOverlay(content: 'Hi')));
      expect(find.text('Hi'), findsOneWidget);
      expect(tester.widget<Text>(find.text('Hi')).style!.shadows, isNotEmpty);
    });

    testWidgets('an outline draws a stroked copy under the fill (no shadow)', (tester) async {
      await tester.pumpWidget(host(const TextOverlay(content: 'Hi', outline: 4)));
      expect(find.text('Hi'), findsNWidgets(2));
      final styles = [for (final t in tester.widgetList<Text>(find.text('Hi'))) t.style!];
      expect(styles.any((s) => s.foreground?.style == PaintingStyle.stroke), isTrue);
      expect(styles.any((s) => s.shadows != null && s.shadows!.isNotEmpty), isFalse);
    });

    testWidgets('a box wraps the text in a translucent black container', (tester) async {
      await tester.pumpWidget(host(const TextOverlay(content: 'Hi', box: true, boxOpacity: 0.5)));
      final box = tester.widget<Container>(find.ancestor(
        of: find.text('Hi'),
        matching: find.byWidgetPredicate((w) => w is Container && w.color != null),
      ));
      expect(box.color!.a, closeTo(0.5, 0.01));
    });
  });

  group('track menu and dialogs', () {
    Future<(ProviderContainer, FakeSubtitleSink)> open(WidgetTester tester,
        {Project? project}) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final sink = FakeSubtitleSink();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          ...fakeOverrides(sink: sink),
          initialProjectProvider.overrideWithValue(project ?? withSubtitles()),
        ],
        child: const TayangApp(),
      ));
      await tester.pumpAndSettle();
      return (ProviderScope.containerOf(tester.element(find.byType(EditorPage))), sink);
    }

    Future<void> openMenu(WidgetTester tester, int trackIndex) async {
      await tester.tap(find.byTooltip('Track options').at(trackIndex));
      await tester.pumpAndSettle();
    }

    testWidgets('text tracks offer style and export; video tracks do not', (tester) async {
      await open(tester);
      await openMenu(tester, 0); // Subtitles (top)
      expect(find.text('Subtitle style…'), findsOneWidget);
      expect(find.text('Export as .srt'), findsOneWidget);
      expect(find.text('Export as .vtt'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5)); // dismiss
      await tester.pumpAndSettle();

      await openMenu(tester, 1); // V1
      expect(find.text('Subtitle style…'), findsNothing);
      expect(find.text('Export as .srt'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('Export as .srt saves the track and tells the user where', (tester) async {
      final (_, sink) = await open(tester);
      await openMenu(tester, 0);
      await tester.tap(find.text('Export as .srt'));
      await tester.pumpAndSettle();

      expect(sink.saved.keys, ['My_Film_Subtitles.srt']);
      expect(sink.saved.values.single, SubtitleWriter.toSrt(cues));
      expect(find.text('Saved subtitles to /exports/My_Film_Subtitles.srt'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('Export as .vtt writes WebVTT', (tester) async {
      final (_, sink) = await open(tester);
      await openMenu(tester, 0);
      await tester.tap(find.text('Export as .vtt'));
      await tester.pumpAndSettle();
      expect(sink.saved.keys, ['My_Film_Subtitles.vtt']);
      expect(sink.saved.values.single, startsWith('WEBVTT'));
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('an empty text track explains there is nothing to export', (tester) async {
      final empty = editor.addTrack(
        const Project(id: 'p', name: 'p', tracks: [Track(id: 'v', kind: TrackKind.video, name: 'V')]),
        TrackKind.text,
        trackId: 'sub',
      );
      final (_, sink) = await open(tester, project: empty);
      await openMenu(tester, 0);
      await tester.tap(find.text('Export as .srt'));
      await tester.pumpAndSettle();
      expect(sink.saved, isEmpty);
      expect(find.text('This track has no text to export.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('presets restyle the whole track in one undo step', (tester) async {
      final (c, _) = await open(tester);
      await openMenu(tester, 0);
      await tester.tap(find.text('Subtitle style…'));
      await tester.pumpAndSettle();
      expect(find.text('Subtitles style'), findsOneWidget);

      await tester.tap(find.widgetWithText(ActionChip, 'Boxed'));
      await tester.pumpAndSettle();
      var clips = c.read(projectProvider).trackById('sub')!.clips;
      expect(clips.every((k) => k.text!.box), isTrue);

      await tester.tap(find.widgetWithText(ActionChip, 'Yellow'));
      await tester.pumpAndSettle();
      clips = c.read(projectProvider).trackById('sub')!.clips;
      expect(clips.every((k) => k.text!.color == 0xFFFFE066 && !k.text!.box), isTrue);

      c.read(projectControllerProvider.notifier).undo();
      await tester.pumpAndSettle();
      clips = c.read(projectProvider).trackById('sub')!.clips;
      expect(clips.every((k) => k.text!.box), isTrue, reason: 'back to Boxed');
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('the size slider resizes every subtitle; release is one undo step', (tester) async {
      final (c, _) = await open(tester);
      await openMenu(tester, 0);
      await tester.tap(find.text('Subtitle style…'));
      await tester.pumpAndSettle();

      final size = find
          .descendant(of: find.byType(AlertDialog), matching: find.byType(Slider))
          .first;
      await tester.drag(size, const Offset(60, 0));
      await tester.pumpAndSettle();
      var clips = c.read(projectProvider).trackById('sub')!.clips;
      expect(clips.every((k) => k.text!.fontSize > 54), isTrue);
      expect(clips.map((k) => k.text!.fontSize).toSet().length, 1, reason: 'same size for all');

      c.read(projectControllerProvider.notifier).undo();
      await tester.pumpAndSettle();
      clips = c.read(projectProvider).trackById('sub')!.clips;
      expect(clips.every((k) => k.text!.fontSize == 54), isTrue);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('the inspector styles a single subtitle clip', (tester) async {
      final (c, _) = await open(tester);
      final first = c.read(projectProvider).trackById('sub')!.clips.first.id;
      c.read(selectionProvider.notifier).select(first);
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Background box'),
        150,
        // The multi-line text field has its own Scrollable: take the panel's list.
        scrollable: find
            .descendant(of: find.byType(InspectorPanel), matching: find.byType(Scrollable))
            .first,
      );
      await tester.ensureVisible(find.text('Background box'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Background box'));
      await tester.pumpAndSettle();

      final clips = c.read(projectProvider).trackById('sub')!.clips;
      expect(clips.first.text!.box, isTrue);
      expect(clips.last.text!.box, isFalse, reason: 'only the selected clip');
      await tester.pump(const Duration(seconds: 3));
    });
  });
}
