import 'dart:io';

import '../../domain/repositories/subtitle_sink.dart';

/// Writes subtitle files next to the exported videos (the path comes from the
/// same resolver the video export uses).
class FileSubtitleSink implements SubtitleSink {
  FileSubtitleSink(this._resolvePath);

  final Future<String> Function(String fileName) _resolvePath;

  @override
  Future<String> save(String fileName, String content) async {
    final path = await _resolvePath(fileName);
    await File(path).writeAsString(content, flush: true);
    return path;
  }
}
