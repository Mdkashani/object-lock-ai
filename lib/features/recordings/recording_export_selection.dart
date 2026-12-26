enum RecordingExportKind {
  videoOnly,
  audioOnly,
  muxedVideo,
}

/// User's per-recording export choice.
///
/// Both tracks are selected by default so the normal Save action produces one
/// MP4 containing the video and synchronized microphone audio.
class RecordingExportSelection {
  const RecordingExportSelection({
    required this.includeVideo,
    required this.includeAudio,
  });

  const RecordingExportSelection.defaults()
      : includeVideo = true,
        includeAudio = true;

  final bool includeVideo;
  final bool includeAudio;

  bool get canExport => includeVideo || includeAudio;

  RecordingExportKind? get outputKind {
    if (includeVideo && includeAudio) {
      return RecordingExportKind.muxedVideo;
    }
    if (includeVideo) return RecordingExportKind.videoOnly;
    if (includeAudio) return RecordingExportKind.audioOnly;
    return null;
  }
}
