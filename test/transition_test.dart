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
import 'package:tayang/domain/models/transition_type.dart';
import 'package:tayang/domain/services/timeline_editor.dart';
import 'package:tayang/presentation/pages/editor_page.dart';
import 'package:tayang/presentation/widgets/inspector/inspector_panel.dart';
import 'package:tayang/presentation/widgets/preview/transition_reveal.dart';

import 'support/fakes.dart';

void main() {
  const editor = TimelineEditor();
  const asset = MediaAsset(
    id: 'a', path: '/tmp/a.mp4', name: 'a.mp4',
    kind: MediaKind.video, duration: Duration(seconds: 4),
  );

  /// a = 0-4s, b = 2-6s with a 2 s crossfade into it.
  Project crossfaded({TransitionType type = TransitionType.fade}) {
    var p = editor.addClipFromAsset(
      const Project(
        id: 'p', name: 'p', assets: [asset],
        tracks: [Track(id: 'v', kind: TrackKind.video, name: 'V')],
      ),
      asset, clipId: 'a', newTrackId: 't',
    );
    p = editor.addClipFromAsset(p, asset, clipId: 'b', newTrackId: 't');
    p = editor.addCrossfade(p, 'a', const Duration(seconds: 2));
    return editor.updateClip(p, 'b', (c) => c.copyWith(transition: type));
  }

  String graph(Project p) => const FfmpegCommandBuilder()
      .build(p, const ExportSettings(), outputPath: 'o.mp4')
      .join(' ');

  int count(String text, String pattern) => pattern.allMatches(text).length;

  group('model', () {
    test('transition defaults to fade, round-trips through JSON, and old files still load', () {
      final b = crossfaded(type: TransitionType.circle).clipById('b')!;
      expect(TimelineClip.fromJson(b.toJson()).transition, TransitionType.circle);
      final old = b.toJson()..remove('transition');
      expect(TimelineClip.fromJson(old).transition, TransitionType.fade);
    });

    test('equality sees the transition', () {
      final b = crossfaded().clipById('b')!;
      expect(b.copyWith(transition: TransitionType.wipeLeft), isNot(b));
    });

    test('opacityAt can ignore the fade-in (a wipe replaces it)', () {
      final b = crossfaded().clipById('b')!;
      final mid = b.start + const Duration(seconds: 1); // halfway through the 2 s fade-in
      expect(b.opacityAt(mid), closeTo(0.5, 1e-6));
      expect(b.opacityAt(mid, ignoreFadeIn: true), 1.0);
    });

    test('removing the crossfade resets the transition style', () {
      var p = crossfaded(type: TransitionType.slideLeft);
      p = editor.removeCrossfade(p, 'b');
      expect(p.clipById('b')!.transition, TransitionType.fade);
      expect(p.clipById('b')!.fadeIn, Duration.zero);
    });

    test('type helpers classify wipes, slides and fade', () {
      expect(TransitionType.fade.usesMask || TransitionType.fade.isSlide, isFalse);
      for (final t in [
        TransitionType.wipeRight, TransitionType.wipeLeft,
        TransitionType.wipeDown, TransitionType.wipeUp, TransitionType.circle,
      ]) {
        expect(t.usesMask, isTrue, reason: t.name);
        expect(t.isSlide, isFalse);
      }
      expect(TransitionType.slideLeft.isSlide && TransitionType.slideRight.isSlide, isTrue);
    });
  });

  group('export graph', () {
    test('plain fade keeps the alpha fade-in and adds no wipe mask', () {
      final g = graph(crossfaded());
      expect(g, contains('fade=t=in:st=2.000:d=2.000:alpha=1'));
      expect(g, isNot(contains('hypot')));
      expect(g, isNot(contains('eval=frame')));
    });

    test('a wipe uses an animated mask INSTEAD of the alpha fade-in', () {
      final g = graph(crossfaded(type: TransitionType.wipeRight));
      expect(g, contains("geq=lum='255*clip((clip(T/2.000,0,1)*1.15-X/W)/0.15,0,1)'"));
      expect(g, contains('flags=bilinear'));
      expect(g, contains('blend=all_mode=multiply'));
      expect(g, isNot(contains('fade=t=in:st=2.000:d=2.000:alpha=1')));
      expect(g, contains('afade=t=in'), reason: 'audio still crossfades');
    });

    test('each wipe direction measures a different axis', () {
      String expr(TransitionType t) => graph(crossfaded(type: t));
      expect(expr(TransitionType.wipeLeft), contains('(1-X/W)'));
      expect(expr(TransitionType.wipeDown), contains('Y/H)/0.15'));
      expect(expr(TransitionType.wipeUp), contains('(1-Y/H)'));
      expect(expr(TransitionType.circle), contains('hypot(X/W-0.5,(Y/H-0.5)*H/W)'));
    });

    test('slides animate the overlay position with time instead of masking', () {
      final left = graph(crossfaded(type: TransitionType.slideLeft));
      expect(left, contains('eval=frame'));
      expect(left, contains('+main_w*(1-min(1,max(0,(t-2.000)/2.000)))'));
      expect(left, isNot(contains('hypot')));
      expect(left, isNot(contains('fade=t=in:st=2.000:d=2.000:alpha=1')));
      expect(graph(crossfaded(type: TransitionType.slideRight)),
          contains('-main_w*(1-min(1,max(0,(t-2.000)/2.000)))'));
    });

    test('a transition style on a clip that does NOT overlap another is ignored', () {
      final solo = editor.updateClip(
        editor.addClipFromAsset(
          const Project(
            id: 'p', name: 'p', assets: [asset],
            tracks: [Track(id: 'v', kind: TrackKind.video, name: 'V')],
          ),
          asset, clipId: 'a', newTrackId: 't',
        ),
        'a',
        (c) => c.copyWith(transition: TransitionType.circle),
      );
      final g = graph(solo);
      expect(g, isNot(contains('hypot')));
      expect(g, isNot(contains('geq=lum')));
      expect(g, isNot(contains('eval=frame')));
    });

    test('a wipe combines with opacity keyframes (two masks)', () {
      var p = crossfaded(type: TransitionType.wipeRight);
      p = editor.setKeyframe(p, 'b', KeyframeProperty.opacity, p.clipById('b')!.start, 0.5);
      final g = graph(p);
      expect(count(g, 'blend=all_mode=multiply'), 2);
      expect(count(g, 'alphamerge'), 1);
    });
  });

  group('preview geometry', () {
    const size = Size(200, 100);

    test('wipes reveal the right part of the frame', () {
      expect(wipeRect(TransitionType.wipeRight, 0.5, size), const Rect.fromLTWH(0, 0, 100, 100));
      expect(wipeRect(TransitionType.wipeLeft, 0.25, size), const Rect.fromLTWH(150, 0, 50, 100));
      expect(wipeRect(TransitionType.wipeDown, 0.5, size), const Rect.fromLTWH(0, 0, 200, 50));
      expect(wipeRect(TransitionType.wipeUp, 0.5, size), const Rect.fromLTWH(0, 50, 200, 50));
      expect(wipeRect(TransitionType.wipeRight, 1.5, size), const Rect.fromLTWH(0, 0, 200, 100),
          reason: 'progress is clamped');
    });

    test('the iris reaches the corners at progress 1', () {
      expect(irisRadius(0, size), 0);
      expect(irisRadius(1, size), closeTo(111.803, 0.01)); // half the diagonal
    });

    test('slides start off-screen and arrive at zero offset', () {
      expect(slideOffsetX(TransitionType.slideLeft, 0, 200), 200);
      expect(slideOffsetX(TransitionType.slideRight, 0, 200), -200);
      expect(slideOffsetX(TransitionType.slideLeft, 0.5, 200), 100);
      expect(slideOffsetX(TransitionType.slideLeft, 1, 200), 0);
    });

    testWidgets('TransitionReveal clips to the wipe rectangle, and is a no-op when done', (tester) async {
      Widget reveal(TransitionType type, double p) => Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: SizedBox(
                width: 200,
                height: 100,
                child: TransitionReveal(type: type, progress: p, child: const ColoredBox(color: Colors.red)),
              ),
            ),
          );

      await tester.pumpWidget(reveal(TransitionType.wipeRight, 0.5));
      final clipper = tester.widget<ClipRect>(find.byType(ClipRect)).clipper!;
      expect(clipper.getClip(size), const Rect.fromLTWH(0, 0, 100, 100));

      await tester.pumpWidget(reveal(TransitionType.wipeRight, 1.0));
      expect(find.byType(ClipRect), findsNothing, reason: 'finished transitions add no clipping');
      await tester.pumpWidget(reveal(TransitionType.fade, 0.3));
      expect(find.byType(ClipRect), findsNothing, reason: 'fades are handled by opacity');
    });
  });

  group('inspector', () {
    Future<ProviderContainer> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [...fakeOverrides(), initialProjectProvider.overrideWithValue(crossfaded())],
        child: const TayangApp(),
      ));
      await tester.pumpAndSettle();
      return ProviderScope.containerOf(tester.element(find.byType(EditorPage)));
    }

    Future<void> reveal(WidgetTester tester, Finder target) => tester.scrollUntilVisible(
          target,
          150,
          scrollable: find.descendant(
              of: find.byType(InspectorPanel), matching: find.byType(Scrollable)),
        );

    testWidgets('style chips appear for the crossfaded clip and change its transition', (tester) async {
      final c = await open(tester);
      c.read(selectionProvider.notifier).select('b');
      await tester.pumpAndSettle();

      await reveal(tester, find.text('Transition style'));
      expect(find.text('Transition style'), findsOneWidget);
      await reveal(tester, find.text('Wipe →'));
      await tester.tap(find.text('Wipe →'));
      await tester.pumpAndSettle();
      expect(c.read(projectProvider).clipById('b')!.transition, TransitionType.wipeRight);

      await reveal(tester, find.text('Circle'));
      await tester.tap(find.text('Circle'));
      await tester.pumpAndSettle();
      expect(c.read(projectProvider).clipById('b')!.transition, TransitionType.circle);

      // One undo step per choice.
      c.read(projectControllerProvider.notifier).undo();
      await tester.pumpAndSettle();
      expect(c.read(projectProvider).clipById('b')!.transition, TransitionType.wipeRight);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('the outgoing clip (and clips without overlap) show no style picker', (tester) async {
      final c = await open(tester);
      c.read(selectionProvider.notifier).select('a');
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Duplicate'));
      expect(find.text('Transition style'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });
  });
}
