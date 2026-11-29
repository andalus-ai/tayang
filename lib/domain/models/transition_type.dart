/// How a clip appears when it overlaps the end of the previous clip on its track
/// (a crossfade). Only meaningful for such overlapping clips.
enum TransitionType {
  fade('Fade'),
  wipeRight('Wipe →'),
  wipeLeft('Wipe ←'),
  wipeDown('Wipe ↓'),
  wipeUp('Wipe ↑'),
  circle('Circle'),
  slideLeft('Slide ←'),
  slideRight('Slide →');

  const TransitionType(this.label);

  final String label;

  /// Revealed through an animated mask (wipes and the circle iris).
  bool get usesMask =>
      this == wipeRight ||
      this == wipeLeft ||
      this == wipeDown ||
      this == wipeUp ||
      this == circle;

  /// The new clip moves in over the old one.
  bool get isSlide => this == slideLeft || this == slideRight;
}
