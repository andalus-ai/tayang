@Tags(['screenshots'])
library;

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Diagnostic: which image-decoding routes work in a headless `flutter test`?
/// (The README screenshot test stalled decoding its demo pictures.)
Uint8List _png(int w, int h) {
  final crcTable = List<int>.generate(256, (n) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
    return c;
  });
  int crc(List<int> data) {
    var c = 0xFFFFFFFF;
    for (final b in data) {
      c = crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
    }
    return c ^ 0xFFFFFFFF;
  }

  List<int> chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    final out = ByteData(4)..setUint32(0, data.length);
    final c = ByteData(4)..setUint32(0, crc(body));
    return [...out.buffer.asUint8List(), ...body, ...c.buffer.asUint8List()];
  }

  final header = ByteData(13)
    ..setUint32(0, w)
    ..setUint32(4, h)
    ..setUint8(8, 8) // bit depth
    ..setUint8(9, 2); // RGB
  final raw = <int>[];
  for (var y = 0; y < h; y++) {
    raw.add(0); // filter: none
    for (var x = 0; x < w; x++) {
      raw.addAll([x * 255 ~/ w, y * 255 ~/ h, 128]);
    }
  }
  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    ...chunk('IHDR', header.buffer.asUint8List()),
    ...chunk('IDAT', ZLibEncoder().convert(raw)),
    ...chunk('IEND', const []),
  ]);
}

void main() {
  const wait = Duration(seconds: 20);

  testWidgets('PROBE 1: instantiateImageCodec on an 8x8 PNG', (tester) async {
    await tester.runAsync(() async {
      debugPrint('PROBE 1 start');
      final codec = await ui.instantiateImageCodec(_png(8, 8)).timeout(wait);
      final frame = await codec.getNextFrame().timeout(wait);
      debugPrint('PROBE 1 OK ${frame.image.width}x${frame.image.height}');
    });
  });

  testWidgets('PROBE 2: instantiateImageCodec on a 1280x720 PNG', (tester) async {
    await tester.runAsync(() async {
      debugPrint('PROBE 2 start');
      final sw = Stopwatch()..start();
      final codec = await ui.instantiateImageCodec(_png(1280, 720)).timeout(wait);
      final frame = await codec.getNextFrame().timeout(wait);
      debugPrint('PROBE 2 OK ${frame.image.width}x${frame.image.height} in ${sw.elapsedMilliseconds} ms');
    });
  });

  testWidgets('PROBE 3: precacheImage(FileImage) inside a pumped app', (tester) async {
    final dir = await Directory.systemTemp.createTemp('probe_');
    final file = File('${dir.path}/p.png')..writeAsBytesSync(_png(64, 64));
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    final context = tester.element(find.byType(SizedBox));
    await tester.runAsync(() async {
      debugPrint('PROBE 3 start');
      await precacheImage(FileImage(file), context).timeout(wait);
      debugPrint('PROBE 3 OK');
    });
  });

  testWidgets('PROBE 4: Image.file renders after a real-async wait', (tester) async {
    final dir = await Directory.systemTemp.createTemp('probe_');
    final file = File('${dir.path}/p.png')..writeAsBytesSync(_png(64, 64));
    await tester.pumpWidget(MaterialApp(home: Image.file(file, width: 64, height: 64)));
    await tester.runAsync(() async {
      debugPrint('PROBE 4 waiting for the image to load');
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await tester.pump();
    final loaded = tester.widget<Image>(find.byType(Image)).image;
    debugPrint('PROBE 4 OK provider=${loaded.runtimeType}');
  });
}
