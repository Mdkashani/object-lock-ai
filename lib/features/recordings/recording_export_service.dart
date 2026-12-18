import 'package:flutter/services.dart';

/// Android-backed media export operations for the recording archive.
///
/// The native implementation uses Android MediaExtractor/MediaMuxer and
/// MediaStore. Original source files remain untouched in app-private storage.
class RecordingExportService {
  const RecordingExportService();

  static const MethodChannel _channel =
      MethodChannel('object_lock_ai/recording_export');

  Future<String> muxRecording({
    required String videoPath,
    required String audioPath,
    required String outputPath,
    required int audioStartOffsetMs,
  }) async {
    final result = await _channel.invokeMethod<String>('muxRecording', {
      'videoPath': videoPath,
      'audioPath': audioPath,
      'outputPath': outputPath,
      'audioStartOffsetMs': audioStartOffsetMs,
    });
    if (result == null || result.isEmpty) {
      throw StateError('The native media muxer did not return an output path.');
    }
    return result;
  }

  Future<String> createVideoThumbnail({
    required String videoPath,
    required String outputPath,
  }) async {
    final result = await _channel.invokeMethod<String>('createVideoThumbnail', {
      'videoPath': videoPath,
      'outputPath': outputPath,
    });
    if (result == null || result.isEmpty) {
      throw StateError('Android did not return the generated thumbnail path.');
    }
    return result;
  }

  Future<String> exportAudioToMusic({
    required String sourcePath,
    required String displayName,
  }) async {
    final result = await _channel.invokeMethod<String>('exportAudioToMusic', {
      'sourcePath': sourcePath,
      'displayName': displayName,
    });
    if (result == null || result.isEmpty) {
      throw StateError('Android did not return the exported audio URI.');
    }
    return result;
  }
}
