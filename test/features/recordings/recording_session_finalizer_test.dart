import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/features/live_camera/recording_session_paths.dart';
import 'package:object_lock_ai/features/recordings/recording_session_finalizer.dart';

void main() {
  group('RecordingSessionFinalizer', () {
    late Directory root;
    late RecordingSessionPaths session;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('recording-finalizer-');
      session = RecordingSessionPaths.fromTimestamp(
        rootDirectory: root.path,
        timestamp: 123,
      );
      await Directory('${root.path}/videos').create();
      await Directory('${root.path}/audio').create();
      await File(session.metadataPath).writeAsString(jsonEncode({
        'recordingId': session.id,
        'audioStartOffsetMs': 185,
        'videoStartedAt': '2026-12-16T10:00:00.000Z',
      }));
    });

    tearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    test('archives the finalized video and separate audio under one session ID', () async {
      final temporaryVideo = File('${root.path}/camera-cache.mp4');
      final audio = File(session.audioPath);
      await temporaryVideo.writeAsBytes([1, 2, 3, 4]);
      await audio.writeAsBytes([5, 6, 7]);

      final result = await const RecordingSessionFinalizer().finalize(
        session: session,
        temporaryVideoPath: temporaryVideo.path,
        audioPath: audio.path,
        videoStoppedAt: DateTime.utc(2026, 12, 16, 10, 1),
        audioStoppedAt: DateTime.utc(2026, 12, 16, 10, 1),
      );

      expect(result.videoPath, session.videoPath);
      expect(result.audioPath, session.audioPath);
      expect(await File(session.videoPath).exists(), isTrue);
      final metadata = jsonDecode(await File(session.metadataPath).readAsString()) as Map;
      expect(metadata['recordingId'], session.id);
      expect(metadata['audioStartOffsetMs'], 185);
      expect(metadata['videoFile'], session.videoPath);
      expect(metadata['audioFile'], session.audioPath);
      expect(metadata['recordingStatus'], 'completed');
    });

    test('preserves audio in the archive when video finalization failed', () async {
      final audio = File(session.audioPath);
      await audio.writeAsBytes([5, 6, 7]);

      final result = await const RecordingSessionFinalizer().finalize(
        session: session,
        temporaryVideoPath: '${root.path}/missing-video.mp4',
        audioPath: audio.path,
      );

      expect(result.videoPath, isNull);
      expect(result.audioPath, session.audioPath);
      final metadata = jsonDecode(await File(session.metadataPath).readAsString()) as Map;
      expect(metadata['videoFile'], isNull);
      expect(metadata['audioFile'], session.audioPath);
      expect(metadata['recordingStatus'], 'audio_only');
    });

    test('rejects a session with no valid media and does not publish metadata', () async {
      await expectLater(
        const RecordingSessionFinalizer().finalize(
          session: session,
          temporaryVideoPath: '${root.path}/missing-video.mp4',
          audioPath: '${root.path}/missing-audio.m4a',
        ),
        throwsA(isA<FileSystemException>()),
      );

      final metadata = jsonDecode(await File(session.metadataPath).readAsString()) as Map;
      expect(metadata['recordingStatus'], isNull);
    });
  });
}
