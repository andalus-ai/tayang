/// Saves a subtitle file and returns where it was written.
abstract interface class SubtitleSink {
  Future<String> save(String fileName, String content);
}
