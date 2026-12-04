import '../models/clip.dart';
import '../models/project.dart';
import '../models/track.dart';
import 'subtitle_parser.dart';

/// Turns a track's text clips back into subtitle files (the inverse of
/// [SubtitleParser]).
abstract final class SubtitleWriter {
  /// The text clips of [trackId] as cues, in time order. Clips with blank text are
  /// skipped.
  static List<SubtitleCue> cuesOfTrack(Project project, String trackId) {
    final track = project.trackById(trackId);
    if (track == null || track.kind != TrackKind.text) return const [];
    final cues = [
      for (final clip in track.clips)
        if (clip.kind == ClipKind.text && (clip.text?.content.trim().isNotEmpty ?? false))
          SubtitleCue(clip.start, clip.end, clip.text!.content.trim()),
    ]..sort((a, b) => a.start.compareTo(b.start));
    return cues;
  }

  /// SubRip (.srt).
  static String toSrt(List<SubtitleCue> cues) {
    final out = StringBuffer();
    for (var i = 0; i < cues.length; i++) {
      out
        ..writeln(i + 1)
        ..writeln('${_time(cues[i].start, ',')} --> ${_time(cues[i].end, ',')}')
        ..writeln(cues[i].text)
        ..writeln();
    }
    return out.toString();
  }

  /// WebVTT (.vtt).
  static String toVtt(List<SubtitleCue> cues) {
    final out = StringBuffer('WEBVTT\n\n');
    for (final cue in cues) {
      out
        ..writeln('${_time(cue.start, '.')} --> ${_time(cue.end, '.')}')
        ..writeln(cue.text)
        ..writeln();
    }
    return out.toString();
  }

  static String _time(Duration d, String separator) {
    final ms = d.inMilliseconds;
    String two(int n) => n.toString().padLeft(2, '0');
    final h = ms ~/ 3600000;
    final m = (ms % 3600000) ~/ 60000;
    final s = (ms % 60000) ~/ 1000;
    final milli = (ms % 1000).toString().padLeft(3, '0');
    return '${two(h)}:${two(m)}:${two(s)}$separator$milli';
  }
}
