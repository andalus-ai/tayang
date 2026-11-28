import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tayang/app.dart';
import 'package:tayang/application/di.dart';
import 'package:tayang/application/project_controller.dart';
import 'package:tayang/application/selection_controller.dart';
import 'package:tayang/domain/models/media_asset.dart';
import 'package:tayang/domain/models/project.dart';
import 'package:tayang/domain/models/track.dart';
import 'package:tayang/domain/services/timeline_editor.dart';
import 'package:tayang/presentation/pages/editor_page.dart';
import 'package:tayang/presentation/widgets/inspector/inspector_panel.dart';

import 'support/fakes.dart';

void main() {
  const editor = TimelineEditor();
  const asset = MediaAsset(
    id: 'a', path: '/x/a.mp4', name: 'a.mp4',
    kind: MediaKind.video, duration: Duration(seconds: 4),
  );
  final project = editor.addClipFromAsset(
    const Project(
      id: 'p', name: 'p', assets: [asset],
      tracks: [Track(id: 'v', kind: TrackKind.video, name: 'V')],
    ),
    asset, clipId: 'c', newTrackId: 't',
  );

  Future<ProviderContainer> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [...fakeOverrides(), initialProjectProvider.overrideWithValue(project)],
      child: const TayangApp(),
    ));
    await tester.pumpAndSettle();
    final c = ProviderScope.containerOf(tester.element(find.byType(EditorPage)));
    c.read(selectionProvider.notifier).select('c');
    await tester.pumpAndSettle();
    return c;
  }

  Future<void> reveal(WidgetTester tester, Finder target) => tester.scrollUntilVisible(
        target,
        150,
        scrollable: find.descendant(
          of: find.byType(InspectorPanel),
          matching: find.byType(Scrollable),
        ),
      );

  testWidgets('rotate buttons cycle the quarter turns both ways', (tester) async {
    final c = await open(tester);
    int rotation() => c.read(projectProvider).clipById('c')!.rotation;

    await reveal(tester, find.byTooltip('Rotate right'));
    await tester.tap(find.byTooltip('Rotate right'));
    await tester.pumpAndSettle();
    expect(rotation(), 1);
    await tester.tap(find.byTooltip('Rotate right'));
    await tester.tap(find.byTooltip('Rotate right'));
    await tester.tap(find.byTooltip('Rotate right'));
    await tester.pumpAndSettle();
    expect(rotation(), 0, reason: 'four turns come back to the start');

    await tester.tap(find.byTooltip('Rotate left'));
    await tester.pumpAndSettle();
    expect(rotation(), 3);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('flip buttons toggle and each click is one undo step', (tester) async {
    final c = await open(tester);
    await reveal(tester, find.byTooltip('Flip horizontally'));

    await tester.tap(find.byTooltip('Flip horizontally'));
    await tester.pumpAndSettle();
    expect(c.read(projectProvider).clipById('c')!.flipH, isTrue);

    await tester.tap(find.byTooltip('Flip vertically'));
    await tester.pumpAndSettle();
    expect(c.read(projectProvider).clipById('c')!.flipV, isTrue);

    c.read(projectControllerProvider.notifier).undo();
    await tester.pumpAndSettle();
    final clip = c.read(projectProvider).clipById('c')!;
    expect((clip.flipH, clip.flipV), (true, false), reason: 'undo reverts only the last flip');
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('dragging the saturation slider is one undo step; reset restores neutral', (tester) async {
    final c = await open(tester);
    await reveal(tester, find.text('Saturation'));

    // Slider row for saturation: drag its thumb left (towards 0).
    final slider = find.descendant(
      of: find.ancestor(of: find.text('Saturation'), matching: find.byType(Column)).first,
      matching: find.byType(Slider),
    );
    await tester.drag(slider, const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(c.read(projectProvider).clipById('c')!.saturation, lessThan(1.0));

    c.read(projectControllerProvider.notifier).undo();
    await tester.pumpAndSettle();
    expect(c.read(projectProvider).clipById('c')!.saturation, 1.0,
        reason: 'the whole drag is a single history entry');

    // Apply several changes, then reset.
    c.read(projectControllerProvider.notifier).updateClip(
          'c',
          (k) => k.copyWith(brightness: 0.3, contrast: 1.5, saturation: 0.2, rotation: 2, flipH: true),
        );
    await tester.pumpAndSettle();
    await reveal(tester, find.text('Reset look'));
    await tester.tap(find.text('Reset look'));
    await tester.pumpAndSettle();
    final clip = c.read(projectProvider).clipById('c')!;
    expect(clip.hasLook || clip.hasGeometry, isFalse);
    await tester.pump(const Duration(seconds: 3));
  });
}
