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
  });

  final String id;
  final String metadataPath;
  final String videoPath;
  final String audioPath;
  final DateTime? recordedAt;
  final bool videoExists;
  final bool audioExists;
  final int audioStartOffsetMs;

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

      final id = (metadata['recordingId'] as String?) ??
          metadataFile.uri.pathSegments.last.replaceFirst('.json', '');
      final videoPath = (metadata['videoFile'] as String?) ??
          '$rootPath/videos/$id.mp4';
      final audioPath = (metadata['audioFile'] as String?) ??
          '$rootPath/audio/$id.m4a';
      // Treat sidecar paths as untrusted; never expose files outside the archive.
      final videoExists = await _isNonEmptyFileWithin(rootPath, videoPath, 'videos');
      final audioExists = await _isNonEmptyFileWithin(rootPath, audioPath, 'audio');
      if (!videoExists && !audioExists) continue;

      final timestamp = metadata['videoStartedAt'] as String?;
      final rawAudioOffset = metadata['audioStartOffsetMs'];
      entries.add(RecordingArchiveEntry(
        id: id,
        metadataPath: metadataFile.path,
        videoPath: videoPath,
        audioPath: audioPath,
        recordedAt: timestamp == null ? null : DateTime.tryParse(timestamp),
        videoExists: videoExists,
        audioExists: audioExists,
        audioStartOffsetMs: rawAudioOffset is num ? rawAudioOffset.round() : 0,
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

  Future<bool> _isNonEmptyFileWithin(
    String rootPath,
    String candidatePath,
    String mediaDirectory,
  ) async {
    try {
      final root = await Directory(rootPath).resolveSymbolicLinks();
      final mediaRoot = await Directory(
        '$root${Platform.pathSeparator}$mediaDirectory',
      ).resolveSymbolicLinks();
      final candidate = File(candidatePath);
      if (!await candidate.exists() || await candidate.length() <= 0) return false;
      final resolved = await candidate.resolveSymbolicLinks();
      return resolved.startsWith('$mediaRoot${Platform.pathSeparator}');
    } on FileSystemException {
      return false;
    }
  }
}
