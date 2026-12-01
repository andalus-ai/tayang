import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../application/project_controller.dart';
import '../common/labeled_slider.dart';

/// Sets a track's volume multiplier. The change is committed (one undo step)
/// when the slider is released.
class TrackVolumeDialog extends ConsumerStatefulWidget {
  const TrackVolumeDialog({super.key, required this.trackId});

  final String trackId;

  @override
  ConsumerState<TrackVolumeDialog> createState() => _TrackVolumeDialogState();
}

class _TrackVolumeDialogState extends ConsumerState<TrackVolumeDialog> {
  late double _value =
      ref.read(projectProvider).trackById(widget.trackId)?.volume ?? 1.0;

  @override
  Widget build(BuildContext context) {
    final name =
        ref.watch(projectProvider.select((p) => p.trackById(widget.trackId)?.name)) ?? 'Track';
    return AlertDialog(
      title: Text('$name volume'),
      content: SizedBox(
        width: 360,
        child: LabeledSlider(
          label: 'Volume',
          value: _value,
          min: 0,
          max: 2,
          divisions: 40,
          format: (v) => '${(v * 100).round()}%',
          onChanged: (v) => setState(() => _value = v),
          onChangeEnd: () => ref
              .read(projectControllerProvider.notifier)
              .updateTrack(widget.trackId, (t) => t.copyWith(volume: _value)),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            setState(() => _value = 1.0);
            ref
                .read(projectControllerProvider.notifier)
                .updateTrack(widget.trackId, (t) => t.copyWith(volume: 1.0));
          },
          child: const Text('Reset'),
        ),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
      ],
    );
  }
}
