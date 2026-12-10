import 'dart:math' as math;

/// Eased speed changes within a clip ("speed ramps").
enum SpeedRampPreset {
  slowDown('Slow down', '1× → 0.25×'),
  speedUp('Speed up', '1× → 3×'),
  recover('Slow-mo to normal', '0.25× → 1×'),
  heroTime('Hero time', '1× → 0.25× → 1×');

  const SpeedRampPreset(this.label, this.description);

  final String label;
  final String description;

  static const defaultSteps = 8;

  /// Speed multiplier for each of [steps] equal slices of the clip's SOURCE media
  /// (applied on top of the clip's own speed). Smooth, so the change doesn't jolt.
  List<double> factors([int steps = defaultSteps]) => [
        for (var i = 0; i < steps; i++) _factor(steps == 1 ? 0.0 : i / (steps - 1)),
      ];

  double _factor(double t) {
    final eased = t * t * (3 - 2 * t); // smoothstep
    return switch (this) {
      SpeedRampPreset.slowDown => 1 + (0.25 - 1) * eased,
      SpeedRampPreset.speedUp => 1 + (3 - 1) * eased,
      SpeedRampPreset.recover => 0.25 + (1 - 0.25) * eased,
      SpeedRampPreset.heroTime => 1 - 0.75 * math.sin(math.pi * t),
    };
  }
}
