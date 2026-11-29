import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../../domain/models/transition_type.dart';

/// The part of [size] revealed by a wipe at [progress] (0..1).
Rect wipeRect(TransitionType type, double progress, Size size) {
  final p = progress.clamp(0.0, 1.0).toDouble();
  return switch (type) {
    TransitionType.wipeRight => Rect.fromLTWH(0, 0, size.width * p, size.height),
    TransitionType.wipeLeft => Rect.fromLTWH(size.width * (1 - p), 0, size.width * p, size.height),
    TransitionType.wipeDown => Rect.fromLTWH(0, 0, size.width, size.height * p),
    TransitionType.wipeUp => Rect.fromLTWH(0, size.height * (1 - p), size.width, size.height * p),
    _ => Rect.fromLTWH(0, 0, size.width, size.height),
  };
}

/// Radius of the circle iris at [progress]; reaches the corners at 1.
double irisRadius(double progress, Size size) =>
    progress.clamp(0.0, 1.0).toDouble() * math.sqrt(size.width * size.width + size.height * size.height) / 2;

/// How far a slide-in clip is still offset horizontally at [progress].
double slideOffsetX(TransitionType type, double progress, double width) {
  final remaining = (1 - progress.clamp(0.0, 1.0).toDouble()) * width;
  return switch (type) {
    TransitionType.slideLeft => remaining,
    TransitionType.slideRight => -remaining,
    _ => 0,
  };
}

/// Shows [child] through the transition at [progress]; the preview counterpart of
/// the export's animated masks and overlay motion. Plain fades are handled by
/// opacity elsewhere, so [TransitionType.fade] (or progress 1) is a no-op.
class TransitionReveal extends StatelessWidget {
  const TransitionReveal({
    super.key,
    required this.type,
    required this.progress,
    required this.child,
  });

  final TransitionType type;
  final double progress;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (type == TransitionType.fade || progress >= 1) return child;

    if (type.isSlide) {
      return ClipRect(
        child: LayoutBuilder(
          builder: (context, box) => Transform.translate(
            offset: Offset(slideOffsetX(type, progress, box.maxWidth), 0),
            child: child,
          ),
        ),
      );
    }
    if (type == TransitionType.circle) {
      return ClipPath(clipper: _IrisClipper(progress), child: child);
    }
    return ClipRect(clipper: _WipeClipper(type, progress), child: child);
  }
}

class _WipeClipper extends CustomClipper<Rect> {
  _WipeClipper(this.type, this.progress);

  final TransitionType type;
  final double progress;

  @override
  Rect getClip(Size size) => wipeRect(type, progress, size);

  @override
  bool shouldReclip(_WipeClipper old) => old.progress != progress || old.type != type;
}

class _IrisClipper extends CustomClipper<Path> {
  _IrisClipper(this.progress);

  final double progress;

  @override
  Path getClip(Size size) => Path()
    ..addOval(Rect.fromCircle(center: size.center(Offset.zero), radius: irisRadius(progress, size)));

  @override
  bool shouldReclip(_IrisClipper old) => old.progress != progress;
}
