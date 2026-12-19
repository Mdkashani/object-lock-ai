import 'dart:convert';
import 'dart:io';

class RecordingArchiveEntry {
  const RecordingArchiveEntry({
    required this.id,
    required this.metadataPath,
    required this.videoPath,
    required this.audioPath,
    required this.recordedAt,
    required this.videoExists,
    required this.audioExists,
    this.audioStartOffsetMs = 0,
    required this.videoSizeBytes,
    required this.audioSizeBytes,
    this.duration,
  });

  final String id;
  final String metadataPath;
  final String videoPath;
  final String audioPath;
  final DateTime? recordedAt;
  final bool videoExists;
  final bool audioExists;
  final int audioStartOffsetMs;
  final int videoSizeBytes;
  final int audioSizeBytes;
  final Duration? duration;

  bool get hasAnyMedia => videoExists || audioExists;
  bool get canMux => videoExists && audioExists;
}

class RecordingArchiveRepository {
  const RecordingArchiveRepository();

  Future<List<RecordingArchiveEntry>> list(String rootPath) async {
    final root = Directory(rootPath);
    if (!await root.exists()) return const [];

    final metadataFiles = await root
        .list()
        .where((entity) => entity is File && entity.path.endsWith('.json'))
        .cast<File>()
        .toList();

    final entries = <RecordingArchiveEntry>[];
    for (final metadataFile in metadataFiles) {
      Map<String, dynamic> metadata = const {};
      try {
        final decoded = jsonDecode(await metadataFile.readAsString());
        if (decoded is Map) metadata = Map<String, dynamic>.from(decoded);
      } catch (_) {
        // Keep the entry discoverable from its stable session ID even if the
        // sidecar is damaged; file existence remains the source of truth.
      }

      final rawId = metadata['recordingId'];
      final fallbackId =
          metadataFile.uri.pathSegments.last.replaceFirst('.json', '');
      final id = rawId is String && rawId.trim().isNotEmpty
          ? rawId.trim()
          : fallbackId;
      final rawVideoPath = metadata['videoFile'];
      final rawAudioPath = metadata['audioFile'];
      final videoPath = rawVideoPath is String
          ? rawVideoPath
          : '$rootPath/videos/$id.mp4';
      final audioPath = rawAudioPath is String
          ? rawAudioPath
          : '$rootPath/audio/$id.m4a';
      // Treat sidecar paths as untrusted; never expose files outside the archive.
      final videoSizeBytes =
          await _fileSizeWithin(rootPath, videoPath, 'videos', '$id.mp4');
      final audioSizeBytes =
          await _fileSizeWithin(rootPath, audioPath, 'audio', '$id.m4a');
      final videoExists = videoSizeBytes > 0;
      final audioExists = audioSizeBytes > 0;
      if (!videoExists && !audioExists) continue;

      final videoStartedRaw = metadata['videoStartedAt'];
      final videoStoppedRaw = metadata['videoStoppedAt'];
      final audioStartedRaw = metadata['audioStartedAt'];
      final audioStoppedRaw = metadata['audioStoppedAt'];
      final recordedAt = videoStartedRaw is String
          ? DateTime.tryParse(videoStartedRaw)
          : null;
      final videoStoppedAt = videoStoppedRaw is String
          ? DateTime.tryParse(videoStoppedRaw)
          : null;
      final audioStartedAt = audioStartedRaw is String
          ? DateTime.tryParse(audioStartedRaw)
          : null;
      final audioStoppedAt = audioStoppedRaw is String
          ? DateTime.tryParse(audioStoppedRaw)
          : null;
      final durationStart = recordedAt ?? audioStartedAt;
      final durationEnd = videoStoppedAt ?? audioStoppedAt;
      final duration = durationStart != null &&
              durationEnd != null &&
              !durationEnd.isBefore(durationStart)
          ? durationEnd.difference(durationStart)
          : null;
      final rawAudioOffset = metadata['audioStartOffsetMs'];
      entries.add(RecordingArchiveEntry(
        id: id,
        metadataPath: metadataFile.path,
        videoPath: videoPath,
        audioPath: audioPath,
        recordedAt: recordedAt ?? audioStartedAt,
        videoExists: videoExists,
        audioExists: audioExists,
        audioStartOffsetMs: rawAudioOffset is num ? rawAudioOffset.round() : 0,
        videoSizeBytes: videoSizeBytes,
        audioSizeBytes: audioSizeBytes,
        duration: duration,
      ));
    }

    entries.sort((a, b) {
      final aTime = a.recordedAt;
      final bTime = b.recordedAt;
      if (aTime == null && bTime == null) return b.id.compareTo(a.id);
      if (aTime == null) return 1;
      if (bTime == null) return -1;
      return bTime.compareTo(aTime);
    });
    return entries;
  }

  Future<int> _fileSizeWithin(
    String rootPath,
    String candidatePath,
    String mediaDirectory,
    String expectedFileName,
  ) async {
    final file = await _resolveFileWithin(
      rootPath,
      candidatePath,
      mediaDirectory,
      expectedFileName,
    );
    if (file == null) return 0;
    try {
      final size = await file.length();
      return size > 0 ? size : 0;
    } on FileSystemException {
      return 0;
    }
  }

  Future<File?> _resolveFileWithin(
    String rootPath,
    String candidatePath,
    String mediaDirectory,
    String expectedFileName,
  ) async {
    try {
      final root = await Directory(rootPath).resolveSymbolicLinks();
      final mediaRoot = await Directory(
        '$root${Platform.pathSeparator}$mediaDirectory',
      ).resolveSymbolicLinks();
      final candidate = File(candidatePath);
      if (!await candidate.exists()) return null;
      final resolved = await candidate.resolveSymbolicLinks();
      final resolvedFile = File(resolved);
      if (resolvedFile.parent.path != mediaRoot ||
          resolvedFile.uri.pathSegments.last != expectedFileName) {
        return null;
      }
      return resolvedFile;
    } on FileSystemException {
      return null;
    }
  }

  /// Deletes only media files inside their expected archive subdirectories.
  /// The sidecar is removed last so a partial filesystem failure stays visible.
  Future<void> delete(
    String rootPath,
    RecordingArchiveEntry entry,
  ) async {
    final video = await _resolveFileWithin(
      rootPath,
      entry.videoPath,
      'videos',
      '${entry.id}.mp4',
    );
    final audio = await _resolveFileWithin(
      rootPath,
      entry.audioPath,
      'audio',
      '${entry.id}.m4a',
    );
    if (video != null) await video.delete();
    if (audio != null) await audio.delete();

    final root = await Directory(rootPath).resolveSymbolicLinks();
    final metadata = File(entry.metadataPath);
    if (await metadata.exists()) {
      final resolved = await metadata.resolveSymbolicLinks();
      final resolvedFile = File(resolved);
      if (resolvedFile.parent.path == root &&
          resolvedFile.uri.pathSegments.last == '${entry.id}.json') {
        await resolvedFile.delete();
      }
    }
  }
}
