import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/features/recordings/recording_archive_repository.dart';

void main() {
  group('RecordingArchiveRepository', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('object-lock-archive-');
    });

    tearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    test('lists paired video and audio from one recording sidecar', () async {
      final videos = Directory('${root.path}/videos');
      final audios = Directory('${root.path}/audio');
      await videos.create();
      await audios.create();
      final video = File('${videos.path}/clip-1.mp4');
      final audio = File('${audios.path}/clip-1.m4a');
      await video.writeAsBytes([1, 2, 3]);
      await audio.writeAsBytes([4, 5, 6]);
      await File('${root.path}/clip-1.json').writeAsString(jsonEncode({
        'recordingId': 'clip-1',
        'videoFile': video.path,
        'audioFile': audio.path,
        'videoStartedAt': '2026-12-15T08:00:00.000Z',
        'audioStartOffsetMs': 240,
      }));

      final entries = await const RecordingArchiveRepository().list(root.path);

      expect(entries, hasLength(1));
      expect(entries.single.id, 'clip-1');
      expect(entries.single.videoExists, isTrue);
      expect(entries.single.audioExists, isTrue);
      expect(entries.single.canMux, isTrue);
      expect(entries.single.audioStartOffsetMs, 240);
    });

    test('keeps video-only recording visible and marks it non-muxable', () async {
      final videos = Directory('${root.path}/videos');
      await videos.create();
      final video = File('${videos.path}/clip-2.mp4');
      await video.writeAsBytes([1, 2, 3]);
      await File('${root.path}/clip-2.json').writeAsString(jsonEncode({
        'recordingId': 'clip-2',
        'videoFile': video.path,
        'audioFile': null,
      }));

      final entries = await const RecordingArchiveRepository().list(root.path);

      expect(entries, hasLength(1));
      expect(entries.single.videoExists, isTrue);
      expect(entries.single.audioExists, isFalse);
      expect(entries.single.canMux, isFalse);
    });

    test('ignores sidecars when all referenced media files are missing', () async {
      await File('${root.path}/orphan.json').writeAsString(jsonEncode({
        'recordingId': 'orphan',
      }));

      final entries = await const RecordingArchiveRepository().list(root.path);

      expect(entries, isEmpty);
    });


    test('rejects sidecar paths outside the archive and zero-byte media', () async {
      final videos = Directory('${root.path}/videos');
      final audios = Directory('${root.path}/audio');
      await videos.create();
      await audios.create();
      final outside = File('${root.parent.path}/outside-secret.mp4');
      final emptyVideo = File('${videos.path}/empty.mp4');
      await outside.writeAsBytes([9, 9, 9]);
      await emptyVideo.writeAsBytes([]);
      await File('${root.path}/unsafe.json').writeAsString(jsonEncode({
        'recordingId': 'unsafe',
        'videoFile': outside.path,
        'audioFile': null,
      }));
      await File('${root.path}/empty.json').writeAsString(jsonEncode({
        'recordingId': 'empty',
        'videoFile': emptyVideo.path,
        'audioFile': null,
      }));

      final entries = await const RecordingArchiveRepository().list(root.path);

      expect(entries, isEmpty);
      await outside.delete();
    });

    test('reports media sizes and duration from sidecar timestamps', () async {
      final videos = Directory('${root.path}/videos');
      final audios = Directory('${root.path}/audio');
      await videos.create();
      await audios.create();
      final video = File('${videos.path}/clip-meta.mp4');
      final audio = File('${audios.path}/clip-meta.m4a');
      await video.writeAsBytes([1, 2, 3, 4, 5]);
      await audio.writeAsBytes([6, 7, 8]);
      await File('${root.path}/clip-meta.json').writeAsString(jsonEncode({
        'recordingId': 'clip-meta',
        'videoFile': video.path,
        'audioFile': audio.path,
        'videoStartedAt': '2026-12-15T08:00:00.000Z',
        'videoStoppedAt': '2026-12-15T08:01:30.000Z',
      }));

      final entry = (await const RecordingArchiveRepository().list(root.path)).single;

      expect(entry.videoSizeBytes, 5);
      expect(entry.audioSizeBytes, 3);
      expect(entry.duration, const Duration(seconds: 90));
    });

    test('deletes only the selected archive entry and its media', () async {
      final videos = Directory('${root.path}/videos');
      final audios = Directory('${root.path}/audio');
      await videos.create();
      await audios.create();
      final video = File('${videos.path}/clip-delete.mp4');
      final audio = File('${audios.path}/clip-delete.m4a');
      final sidecar = File('${root.path}/clip-delete.json');
      await video.writeAsBytes([1, 2, 3]);
      await audio.writeAsBytes([4, 5, 6]);
      await sidecar.writeAsString(jsonEncode({
        'recordingId': 'clip-delete',
        'videoFile': video.path,
        'audioFile': audio.path,
      }));
      final entry = (await const RecordingArchiveRepository().list(root.path)).single;

      await const RecordingArchiveRepository().delete(root.path, entry);

      expect(await video.exists(), isFalse);
      expect(await audio.exists(), isFalse);
      expect(await sidecar.exists(), isFalse);
    });

    test('rejects a sidecar that points to another recording media', () async {
      final videos = Directory('${root.path}/videos');
      final audios = Directory('${root.path}/audio');
      await videos.create();
      await audios.create();
      final otherVideo = File('${videos.path}/other-recording.mp4');
      final otherAudio = File('${audios.path}/other-recording.m4a');
      await otherVideo.writeAsBytes([1, 2, 3]);
      await otherAudio.writeAsBytes([4, 5, 6]);
      await File('${root.path}/forged.json').writeAsString(jsonEncode({
        'recordingId': 'forged',
        'videoFile': otherVideo.path,
        'audioFile': otherAudio.path,
      }));

      final entries = await const RecordingArchiveRepository().list(root.path);

      expect(entries, isEmpty);
      expect(await otherVideo.exists(), isTrue);
      expect(await otherAudio.exists(), isTrue);
    });

    test('uses audio timestamps for audio-only recording duration', () async {
      final audios = Directory('${root.path}/audio');
      await audios.create();
      final audio = File('${audios.path}/audio-only.m4a');
      await audio.writeAsBytes([1, 2, 3, 4]);
      await File('${root.path}/audio-only.json').writeAsString(jsonEncode({
        'recordingId': 'audio-only',
        'audioFile': audio.path,
        'audioStartedAt': '2026-12-15T08:00:00.000Z',
        'audioStoppedAt': '2026-12-15T08:00:45.000Z',
      }));

      final entry = (await const RecordingArchiveRepository().list(root.path)).single;

      expect(entry.recordedAt, DateTime.utc(2026, 12, 15, 8));
      expect(entry.duration, const Duration(seconds: 45));
    });

    test('returns an empty archive when the root directory is absent', () async {
      final missing = Directory('${root.path}/missing');

      expect(await const RecordingArchiveRepository().list(missing.path), isEmpty);
    });
  });
}
