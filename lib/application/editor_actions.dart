import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models/clip.dart';
import '../domain/services/subtitle_writer.dart';
import '../domain/models/media_asset.dart';
import '../domain/models/project.dart';
import '../domain/models/track.dart';
import 'clipboard_controller.dart';
import 'di.dart';
import 'playback_controller.dart';
import 'project_controller.dart';
import 'selection_controller.dart';

/// Use-case layer: orchestrates several controllers so that toolbar buttons,
/// keyboard shortcuts and drag-and-drop all trigger exactly the same behaviour.
class EditorActions {
  EditorActions(this._ref);

  final Ref _ref;

  ProjectController get _project => _ref.read(projectControllerProvider.notifier);
  PlaybackController get _playback => _ref.read(playbackProvider.notifier);
  SelectionController get _selection => _ref.read(selectionProvider.notifier);
  Duration get _playhead => _ref.read(playbackProvider).position;
  String? get _selectedId => _ref.read(selectionProvider);

  void addAsset(MediaAsset asset, {Duration? at, String? trackId}) {
    final id = _project.addClipFromAsset(asset, at: at ?? _playhead, trackId: trackId);
    _selection.select(id);
  }

  void addText() => _selection.select(_project.addText(at: _playhead));

  void addTrack(TrackKind kind) => _project.addTrack(kind);

  /// Splits the selected clip if the playhead is inside it, otherwise every
  /// unlocked clip under the playhead.
  void splitAtPlayhead() {
    final at = _playhead;
    final id = _selectedId;
    final clip = id == null ? null : _ref.read(projectProvider).clipById(id);
    final selectedUnderPlayhead = clip != null && clip.containsTime(at);
    _project.splitAt(at, clipId: selectedUnderPlayhead ? id : null);
  }

  void deleteSelected({bool ripple = false}) {
    final id = _selectedId;
    if (id != null) _project.deleteClip(id, ripple: ripple);
  }

  void duplicateSelected() {
    final id = _selectedId;
    if (id != null) _selection.select(_project.duplicateClip(id));
  }

  TimelineClip? get _selectedClip {
    final id = _selectedId;
    return id == null ? null : _ref.read(projectProvider).clipById(id);
  }

  void copySelected() {
    final clip = _selectedClip;
    if (clip != null) _ref.read(clipboardProvider.notifier).copy(clip);
  }

  void cutSelected() {
    copySelected();
    deleteSelected();
  }

  void paste() {
    final clip = _ref.read(clipboardProvider);
    if (clip != null) _selection.select(_project.pasteClip(clip));
  }

  void addTransitionToSelected() {
    final id = _selectedId;
    if (id != null) _project.addTransition(id);
  }

  /// Writes a text track's clips to a `.srt` (or `.vtt`) file next to the video
  /// exports. Returns the file path, or null when the track has no text.
  Future<String?> exportSubtitles(String trackId, {bool vtt = false}) async {
    final project = _ref.read(projectProvider);
    final cues = SubtitleWriter.cuesOfTrack(project, trackId);
    final track = project.trackById(trackId);
    if (cues.isEmpty || track == null) return null;
    String safe(String s) => s.replaceAll(RegExp(r'[^\w\-]+'), '_');
    final name = '${safe(project.name)}_${safe(track.name)}.${vtt ? 'vtt' : 'srt'}';
    final content = vtt ? SubtitleWriter.toVtt(cues) : SubtitleWriter.toSrt(cues);
    return _ref.read(subtitleSinkProvider).save(name, content);
  }

  void detachAudioFromSelected() {
    final id = _selectedId;
    if (id == null) return;
    final audioId = _project.detachAudio(id);
    if (audioId != null) _selection.select(audioId);
  }

  void addCrossfadeToSelected() {
    final id = _selectedId;
    if (id != null) _project.addCrossfade(id);
  }

  void removeCrossfadeFromSelected() {
    final id = _selectedId;
    if (id != null) _project.removeCrossfade(id);
  }

  void newProject() {
    _playback.pause();
    _playback.seek(Duration.zero);
    _project.replaceProject(Project.empty());
  }

  void togglePlay() => _playback.toggle();
  void seekToStart() => _playback.seek(Duration.zero);
  void seekToEnd() => _playback.seek(_ref.read(projectProvider).duration);
  void stepFrames(int frames) => _playback.stepFrames(frames);
  void undo() => _project.undo();
  void redo() => _project.redo();
}

final editorActionsProvider =
    Provider<EditorActions>((ref) => EditorActions(ref));
