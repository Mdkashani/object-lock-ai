import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/features/live_camera/recording_session_paths.dart';

void main() {
  group('RecordingSessionPaths', () {
    test('uses one stable ID for silent video, audio, and metadata', () {
      final paths = RecordingSessionPaths.fromTimestamp(
        rootDirectory: '/app/recordings',
        timestamp: 123456789,
      );

      expect(paths.id, 'object-lock-123456789');
      expect(paths.videoPath, '/app/recordings/videos/object-lock-123456789.mp4');
      expect(paths.audioPath, '/app/recordings/audio/object-lock-123456789.m4a');
      expect(paths.metadataPath, '/app/recordings/object-lock-123456789.json');
    });
  });
}
