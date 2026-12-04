import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../application/project_controller.dart';
import '../../../domain/models/clip.dart';
import '../../../domain/models/subtitle_style.dart';
import '../common/labeled_slider.dart';

/// Restyles every text clip of a (subtitle) track at once.
class SubtitleStyleDialog extends ConsumerWidget {
  const SubtitleStyleDialog({super.key, required this.trackId});

  final String trackId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(projectProvider.select((p) => p.trackById(trackId)));
    final controller = ref.read(projectControllerProvider.notifier);
    // Show the first clip's values as the track's current style.
    final current = track?.clips
            .where((c) => c.text != null)
            .map((c) => c.text!)
            .firstOrNull ??
        const TextOverlay(fontSize: 54, y: 0.88);

    void live(TextOverlay Function(TextOverlay) change) =>
        controller.restyleTextTrackLive(trackId, change);

    return AlertDialog(
      title: Text('${track?.name ?? 'Subtitles'} style'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in SubtitlePreset.values)
                    Tooltip(
                      message: preset.description,
                      child: ActionChip(
                        label: Text(preset.label),
                        onPressed: () => controller.restyleTextTrack(trackId, preset.apply),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              LabeledSlider(
                label: 'Size',
                value: current.fontSize,
                min: 24,
                max: 140,
                format: (v) => '${v.round()} px',
                onChanged: (v) => live((t) => t.copyWith(fontSize: v)),
                onChangeEnd: controller.endGesture,
              ),
              LabeledSlider(
                label: 'Vertical position',
                value: current.y,
                min: 0,
                max: 1,
                format: (v) => '${(v * 100).round()}%',
                onChanged: (v) => live((t) => t.copyWith(y: v)),
                onChangeEnd: controller.endGesture,
              ),
              LabeledSlider(
                label: 'Outline',
                value: current.outline,
                min: 0,
                max: 10,
                format: (v) => v < 0.05 ? 'none' : '${v.toStringAsFixed(1)} px',
                onChanged: (v) => live((t) => t.copyWith(outline: v)),
                onChangeEnd: controller.endGesture,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Background box'),
                value: current.box,
                onChanged: (v) =>
                    controller.restyleTextTrack(trackId, (t) => t.copyWith(box: v)),
              ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
      ],
    );
  }
}
