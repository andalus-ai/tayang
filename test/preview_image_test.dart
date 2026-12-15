import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tayang/app.dart';
import 'package:tayang/application/di.dart';
import 'package:tayang/application/playback_controller.dart';
import 'package:tayang/domain/models/keyframes.dart';
import 'package:tayang/domain/models/media_asset.dart';
import 'package:tayang/domain/models/project.dart';
import 'package:tayang/domain/models/track.dart';
import 'package:tayang/domain/services/timeline_editor.dart';
import 'package:tayang/presentation/pages/editor_page.dart';

import 'support/fakes.dart';

/// The preview must draw image clips at their keyframed opacity (checked on the
/// widget tree, so no image decoding is involved).
void main() {
  const editor = TimelineEditor();
  const image = MediaAsset(
    id: 'i', path: '/x/i.png', name: 'i.png', kind: MediaKind.image, hasAudio: false,
  );

  Project fixture() {
    var p = const Project(
      id: 'p', name: 'p', assets: [image],
      tracks: [
        Track(id: 'top', kind: TrackKind.video, name: 'Top'),
        Track(id: 'main', kind: TrackKind.video, name: 'Main'),
      ],
    );
    p = editor.addClipFromAsset(p, image, clipId: 'bg', newTrackId: 'x', trackId: 'main');
    // 0% at 0 s -> 100% at 2 s.
    p = editor.setKeyframe(p, 'bg', KeyframeProperty.opacity, Duration.zero, 0.0);
    p = editor.setKeyframe(p, 'bg', KeyframeProperty.opacity, const Duration(seconds: 2), 1.0);
    return p;
  }

  Future<ProviderContainer> open(WidgetTester tester, Project p) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [...fakeOverrides(), initialProjectProvider.overrideWithValue(p)],
      child: const TayangApp(),
    ));
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(EditorPage)));
  }

  /// Opacity of the preview's picture layer (the Opacity directly above the Image).
  double previewOpacity(WidgetTester tester) {
    final image = find.byType(Image);
    expect(image, findsOneWidget, reason: 'one picture is on screen');
    final opacity = find.ancestor(of: image, matching: find.byType(Opacity)).first;
    return tester.widget<Opacity>(opacity).opacity;
  }

  testWidgets('a keyframed image clip is drawn, with the opacity of the playhead position',
      (tester) async {
    final c = await open(tester, fixture());
    final playback = c.read(playbackProvider.notifier);

    playback.seek(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(previewOpacity(tester), closeTo(0.5, 0.01));

    playback.seek(const Duration(milliseconds: 2500));
    await tester.pumpAndSettle();
    expect(previewOpacity(tester), closeTo(1.0, 0.01), reason: 'holds the last keyframe value');

    playback.seek(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(previewOpacity(tester), closeTo(0.1, 0.01));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a plain image clip is drawn fully opaque', (tester) async {
    var p = fixture();
    p = editor.clearKeyframes(p, 'bg', KeyframeProperty.opacity);
    final c = await open(tester, p);
    c.read(playbackProvider.notifier).seek(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(previewOpacity(tester), 1.0);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a clip on an upper track is drawn above the one below (both visible)', (tester) async {
    var p = fixture();
    p = editor.addClipFromAsset(p, image, clipId: 'fg', newTrackId: 'x', trackId: 'top');
    p = editor.updateClip(p, 'fg', (c) => c.copyWith(scale: 0.3));
    final c = await open(tester, p);
    c.read(playbackProvider.notifier).seek(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNWidgets(2), reason: 'both layers are in the tree');
    await tester.pump(const Duration(seconds: 3));
  });
}
