import 'package:flutter/material.dart';

import '../../../domain/models/clip.dart';

/// A text clip as drawn in the preview, with its optional outline and background
/// box (the export draws the same with FFmpeg's `borderw` and `box`).
/// [scale] converts canvas pixels to preview pixels.
class SubtitleText extends StatelessWidget {
  const SubtitleText({super.key, required this.text, required this.scale});

  final TextOverlay text;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final size = text.fontSize * scale;
    const weight = FontWeight.w700;
    final plain = !text.box && text.outline <= 0;

    Widget label = Text(
      text.content,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: size,
        color: Color(text.color),
        fontWeight: weight,
        // Without an outline or box a soft shadow keeps white text readable.
        shadows: plain ? const [Shadow(blurRadius: 6, color: Colors.black87)] : null,
      ),
    );

    if (text.outline > 0) {
      label = Stack(
        children: [
          // A stroke is centred on the glyph edge, so double it to match an outer border.
          Text(
            text.content,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: size,
              fontWeight: weight,
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeJoin = StrokeJoin.round
                ..strokeWidth = text.outline * scale * 2
                ..color = Colors.black,
            ),
          ),
          label,
        ],
      );
    }

    if (text.box) {
      label = Container(
        padding: EdgeInsets.all(size * 0.25),
        color: Colors.black.withAlpha((text.boxOpacity.clamp(0.0, 1.0) * 255).round()),
        child: label,
      );
    }
    return label;
  }
}
