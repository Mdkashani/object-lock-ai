import 'dart:convert';
import 'dart:io';

import '../live_camera/recording_session_paths.dart';

class RecordingFinalizationResult {
  const RecordingFinalizationResult({
    required this.videoPath,
    required this.audioPath,
  });

  final String? videoPath;
  final String? audioPath;
}

/// Persists completed media and the sidecar that binds them to one session.
///
/// A valid audio source is retained even when the camera's temporary video
/// cannot be finalized. Empty or missing media are never published.
class RecordingSessionFinalizer {
  const RecordingSessionFinalizer();

  Future<RecordingFinalizationResult> finalize({
    required RecordingSessionPaths session,
    String? temporaryVideoPath,
    String? audioPath,
    DateTime? videoStoppedAt,
    DateTime? audioStoppedAt,
  }) async {
    String? savedVideoPath;
    if (temporaryVideoPath != null) {
      final temporaryVideo = File(temporaryVideoPath);
      if (await temporaryVideo.exists() && await temporaryVideo.length() > 0) {
        final destination = File(session.videoPath);
        await destination.parent.create(recursive: true);
        final savedVideo = await temporaryVideo.copy(destination.path);
        if (await savedVideo.length() > 0) {
          savedVideoPath = savedVideo.path;
        } else {
          await savedVideo.delete();
        }
      }
    }

    String? savedAudioPath;
    if (audioPath != null) {
      final audioFile = File(audioPath);
      if (await audioFile.exists() && await audioFile.length() > 0) {
        savedAudioPath = audioFile.path;
      }
    }

    if (savedVideoPath == null && savedAudioPath == null) {
      throw FileSystemException(
        'No valid video or audio media could be finalized.',
        session.id,
      );
    }

    final metadataFile = File(session.metadataPath);
    Map<String, dynamic> metadata = <String, dynamic>{};
    if (await metadataFile.exists()) {
      try {
        final decoded = jsonDecode(await metadataFile.readAsString());
        if (decoded is Map) {
          metadata = Map<String, dynamic>.from(decoded);
        }
      } on FormatException {
        // Rebuild a damaged sidecar from the stable session information.
      }
    }

    metadata.addAll({
      'recordingId': session.id,
      'videoFile': savedVideoPath,
      'audioFile': savedAudioPath,
      'videoStoppedAt': videoStoppedAt?.toIso8601String(),
      'audioStoppedAt': audioStoppedAt?.toIso8601String(),
      'audioStatus': savedAudioPath == null ? 'unavailable' : 'saved',
      'recordingStatus': savedVideoPath != null
          ? (savedAudioPath != null ? 'completed' : 'video_only')
          : 'audio_only',
    });

    await metadataFile.parent.create(recursive: true);
    await metadataFile.writeAsString(jsonEncode(metadata));
    return RecordingFinalizationResult(
      videoPath: savedVideoPath,
      audioPath: savedAudioPath,
    );
  }
}
