/// File paths that pair the silent video and separate microphone track
/// created by one camera-recording action.
class RecordingSessionPaths {
  const RecordingSessionPaths({
    required this.id,
    required this.videoPath,
    required this.audioPath,
    required this.metadataPath,
  });

  final String id;
  final String videoPath;
  final String audioPath;
  final String metadataPath;

  factory RecordingSessionPaths.fromTimestamp({
    required String rootDirectory,
    required int timestamp,
  }) {
    final id = 'object-lock-$timestamp';
    return RecordingSessionPaths(
      id: id,
      videoPath: '$rootDirectory/videos/$id.mp4',
      audioPath: '$rootDirectory/audio/$id.m4a',
      metadataPath: '$rootDirectory/$id.json',
    );
  }
}
