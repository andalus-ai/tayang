import 'clip.dart';

/// One-click looks for subtitle / caption text.
enum SubtitlePreset {
  classic('Classic', 'White with a black outline'),
  boxed('Boxed', 'White on a dark box'),
  yellow('Yellow', 'Yellow with a black outline'),
  plain('Plain', 'White, no outline');

  const SubtitlePreset(this.label, this.description);

  final String label;
  final String description;

  /// Restyles [text] with this look, keeping its words, size and position.
  TextOverlay apply(TextOverlay text) => switch (this) {
        SubtitlePreset.classic =>
          text.copyWith(color: 0xFFFFFFFF, outline: 3.0, box: false),
        SubtitlePreset.boxed =>
          text.copyWith(color: 0xFFFFFFFF, outline: 0.0, box: true, boxOpacity: 0.65),
        SubtitlePreset.yellow =>
          text.copyWith(color: 0xFFFFE066, outline: 3.0, box: false),
        SubtitlePreset.plain =>
          text.copyWith(color: 0xFFFFFFFF, outline: 0.0, box: false),
      };
}
