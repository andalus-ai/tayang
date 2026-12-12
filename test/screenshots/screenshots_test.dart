@Tags(['screenshots'])
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tayang/app.dart';
import 'package:tayang/application/di.dart';
import 'package:tayang/application/playback_controller.dart';
import 'package:tayang/application/selection_controller.dart';
import 'package:tayang/domain/models/keyframes.dart';
import 'package:tayang/domain/models/media_asset.dart';
import 'package:tayang/domain/models/project.dart';
import 'package:tayang/domain/models/track.dart';
import 'package:tayang/domain/services/timeline_editor.dart';
import 'package:tayang/presentation/pages/editor_page.dart';

import '../support/fakes.dart';

/// Renders the real UI with a demo project to docs/screenshots/*.png.
/// Run with: flutter test --tags screenshots --update-goldens test/screenshots
Future<void> _loadFonts() async {
  // Real glyphs instead of the test font's boxes.
  final text = FontLoader('Roboto')..addFont(rootBundle.load('assets/fonts/DejaVuSans.ttf'));
  await text.load();
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null) {
    final icons = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    if (icons.existsSync()) {
      final loader = FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
      await loader.load();
    }
  }
}

/// Minimal PNG encoder (8-bit RGB), so the demo pictures need no GPU and no packages.
Uint8List _encodePng(int w, int h, Uint8List rgb) {
  final table = List<int>.generate(256, (n) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
    return c;
  });
  int crc(List<int> data) {
    var c = 0xFFFFFFFF;
    for (final b in data) {
      c = table[(c ^ b) & 0xFF] ^ (c >> 8);
    }
    return c ^ 0xFFFFFFFF;
  }

  List<int> chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    final length = ByteData(4)..setUint32(0, data.length);
    final check = ByteData(4)..setUint32(0, crc(body));
    return [...length.buffer.asUint8List(), ...body, ...check.buffer.asUint8List()];
  }

  final header = ByteData(13)
    ..setUint32(0, w)
    ..setUint32(4, h)
    ..setUint8(8, 8) // bit depth
    ..setUint8(9, 2); // colour type: RGB
  final raw = BytesBuilder();
  for (var y = 0; y < h; y++) {
    raw.addByte(0); // filter: none
    raw.add(rgb.sublist(y * w * 3, (y + 1) * w * 3));
  }
  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    ...chunk('IHDR', header.buffer.asUint8List()),
    ...chunk('IDAT', ZLibEncoder().convert(raw.toBytes())),
    ...chunk('IEND', const []),
  ]);
}

/// A two-colour gradient picture with a sun and a hill, written as a PNG.
String _picture(Directory dir, String name, int rgbA, int rgbB) {
  const w = 1280, h = 720;
  final rgb = Uint8List(w * h * 3);
  int channel(int value, int shift) => (value >> shift) & 0xFF;
  var offset = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final t = x / w * 0.5 + y / h * 0.5;
      final sun = (x - w * 0.72) * (x - w * 0.72) + (y - h * 0.3) * (y - h * 0.3) < 90 * 90;
      final hill = y > h * 0.76 + math.sin(x / w * math.pi * 2) * h * 0.05;
      for (final shift in [16, 8, 0]) {
        var v = channel(rgbA, shift) + (channel(rgbB, shift) - channel(rgbA, shift)) * t;
        if (sun) v = v * 0.2 + 255 * 0.8;
        if (hill) v *= 0.62;
        rgb[offset++] = v.round().clamp(0, 255);
      }
    }
  }
  final file = File('${dir.path}/$name.png')..writeAsBytesSync(_encodePng(w, h, rgb));
  return file.path;
}

Project _demo(Map<String, String> pics) {
  const editor = TimelineEditor();
  MediaAsset image(String id, String name) => MediaAsset(
        id: id, path: pics[id]!, name: name, kind: MediaKind.image, hasAudio: false);
  final lisbon = image('lisbon', 'Lisbon.jpg');
  final sintra = image('sintra', 'Sintra.jpg');
  final coast = image('coast', 'Coast.jpg');
  final logo = image('logo', 'Logo.png');
  const drone = MediaAsset(
    id: 'drone', path: '/demo/Drone.mp4', name: 'Drone.mp4',
    kind: MediaKind.video, duration: Duration(seconds: 9),
  );
  const music = MediaAsset(
    id: 'music', path: '/demo/Soundtrack.mp3', name: 'Soundtrack.mp3',
    kind: MediaKind.audio, duration: Duration(seconds: 30),
  );

  var p = Project(
    id: 'demo',
    name: 'Summer in Lisbon',
    assets: [lisbon, sintra, coast, drone, logo, music],
    tracks: const [
      Track(id: 'txt', kind: TrackKind.text, name: 'Titles'),
      Track(id: 'v2', kind: TrackKind.video, name: 'Overlay'),
      Track(id: 'v1', kind: TrackKind.video, name: 'Main'),
      Track(id: 'a1', kind: TrackKind.audio, name: 'Music'),
    ],
  );
  p = editor.addClipFromAsset(p, lisbon, clipId: 'lisbon', newTrackId: 'x', trackId: 'v1');
  p = editor.addClipFromAsset(p, sintra, clipId: 'sintra', newTrackId: 'x', trackId: 'v1');
  p = editor.addClipFromAsset(p, coast, clipId: 'coast', newTrackId: 'x', trackId: 'v1');
  p = editor.addClipFromAsset(p, drone, clipId: 'drone', newTrackId: 'x', trackId: 'v1');
  p = editor.addCrossfade(p, 'lisbon', const Duration(seconds: 1));
  p = editor.addCrossfade(p, 'sintra', const Duration(seconds: 1));
  p = editor.addClipFromAsset(p, logo, clipId: 'logo', newTrackId: 'x',
      trackId: 'v2', at: const Duration(seconds: 1));
  p = editor.trimClipEnd(p, 'logo', const Duration(seconds: 7));
  p = editor.updateClip(p, 'logo', (c) => c.copyWith(scale: 0.22, offsetX: 0.36, offsetY: -0.34));
  p = editor.addClipFromAsset(p, music, clipId: 'music', newTrackId: 'x',
      trackId: 'a1', at: Duration.zero);
  p = editor.addTextClip(p, clipId: 'title', newTrackId: 'x', at: const Duration(seconds: 1));
  p = editor.updateClip(p, 'title', (c) => c.copyWith(
      text: c.text!.copyWith(content: 'Summer in Lisbon', fontSize: 110, y: 0.82)));
  // Keyframes so the inspector shows them.
  p = editor.setKeyframe(p, 'lisbon', KeyframeProperty.opacity, Duration.zero, 0.0);
  p = editor.setKeyframe(p, 'lisbon', KeyframeProperty.opacity, const Duration(seconds: 2), 1.0);
  return p;
}

Future<ProviderContainer> _launch(WidgetTester tester, Project project, Size size,
    {double pixelRatio = 1.0}) async {
  tester.view.physicalSize = size * pixelRatio;
  tester.view.devicePixelRatio = pixelRatio;
  addTearDown(tester.view.reset);
  debugPrint('STEP launch: pumpWidget');
  await tester.pumpWidget(ProviderScope(
    overrides: [...fakeOverrides(), initialProjectProvider.overrideWithValue(project)],
    child: const TayangApp(),
  ));
  await tester.pumpAndSettle();
  debugPrint('STEP launch: settled, precaching');
  final context = tester.element(find.byType(EditorPage));
  // `precacheImage(FileImage)` hangs in headless tests (see decode_probe_test.dart),
  // but the engine's own codec works. Decode the pictures ourselves and seed the
  // image cache under the key `Image.file` looks up, so it never touches the disk.
  await tester.runAsync(() async {
    for (final a in project.assets.where((a) => a.kind == MediaKind.image)) {
      debugPrint('STEP decode ${a.name}');
      final codec = await ui.instantiateImageCodec(await File(a.path).readAsBytes());
      final frame = await codec.getNextFrame();
      imageCache.putIfAbsent(
        FileImage(File(a.path)),
        () => OneFrameImageStreamCompleter(
          SynchronousFuture(ImageInfo(image: frame.image)),
        ),
      );
    }
  });
  debugPrint('STEP launch: precached');
  final container = ProviderScope.containerOf(context);
  container.read(playbackProvider.notifier).seek(const Duration(milliseconds: 2500));
  await tester.pumpAndSettle();
  return container;
}

void main() {
  late Project demo;

  setUpAll(() async {
    await _loadFonts();
    final dir = await Directory.systemTemp.createTemp('tayang_shots_');
    final pics = {
      'lisbon': _picture(dir, 'lisbon', 0xFF8A5B, 0x3E6BD6),
      'sintra': _picture(dir, 'sintra', 0x2E9E78, 0x1B2A41),
      'coast': _picture(dir, 'coast', 0x6BD6FF, 0x8A5BD1),
      'logo': _picture(dir, 'logo', 0xFFD84D, 0xFF5C6C),
    };
    demo = _demo(pics);
  });

  const desktop = Size(1600, 1000);

  testWidgets('editor overview', (tester) async {
    final c = await _launch(tester, demo, desktop);
    c.read(selectionProvider.notifier).select('lisbon');
    await tester.pumpAndSettle();
    await expectLater(find.byType(TayangApp),
        matchesGoldenFile('../../docs/screenshots/editor.png'));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('export dialog', (tester) async {
    await _launch(tester, demo, desktop);
    debugPrint('STEP export: tapping');
    await tester.tap(find.text('Export'));
    debugPrint('STEP export: tapped, settling');
    await tester.pumpAndSettle();
    debugPrint('STEP export: settled');
    await expectLater(find.byType(TayangApp),
        matchesGoldenFile('../../docs/screenshots/export.png'));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('welcome and shortcuts', (tester) async {
    await _launch(tester, demo, desktop);
    await tester.tap(find.byTooltip('Help & shortcuts'));
    await tester.pumpAndSettle();
    await expectLater(find.byType(TayangApp),
        matchesGoldenFile('../../docs/screenshots/help.png'));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('phone layout', (tester) async {
    await _launch(tester, demo, const Size(412, 860), pixelRatio: 2.0);
    await expectLater(find.byType(TayangApp),
        matchesGoldenFile('../../docs/screenshots/mobile.png'));
    await tester.pump(const Duration(seconds: 3));
  });
}
