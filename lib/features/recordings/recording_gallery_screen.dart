import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:gal/gal.dart';
import 'package:just_audio/just_audio.dart';
import 'package:video_player/video_player.dart';

import 'recording_archive_repository.dart';
import 'recording_export_selection.dart';
import 'recording_export_service.dart';

class RecordingGalleryScreen extends StatefulWidget {
  const RecordingGalleryScreen({
    required this.rootPath,
    super.key,
    this.archive = const RecordingArchiveRepository(),
    this.exportService = const RecordingExportService(),
  });

  final String rootPath;
  final RecordingArchiveRepository archive;
  final RecordingExportService exportService;

  @override
  State<RecordingGalleryScreen> createState() => _RecordingGalleryScreenState();
}

class _RecordingGalleryScreenState extends State<RecordingGalleryScreen> {
  final AudioPlayer _audioPlayer = AudioPlayer();
  List<RecordingArchiveEntry> _entries = const [];
  bool _loading = true;
  bool _exporting = false;
  String? _deletingId;
  String? _playingAudioPath;
  String? _error;
  String _filter = 'all';
  final Map<String, Future<String?>> _thumbnailFutures = {};
  StreamSubscription<PlayerState>? _playerStateSubscription;

  @override
  void initState() {
    super.initState();
    _playerStateSubscription = _audioPlayer.playerStateStream.listen((_) {
      if (mounted) setState(() {});
    });
    unawaited(_loadArchive());
  }

  Future<void> _loadArchive() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final entries = await widget.archive.list(widget.rootPath);
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'آرشیو ضبط‌ها بارگذاری نشد: $error';
        _loading = false;
      });
    }
  }

  List<RecordingArchiveEntry> get _visibleEntries {
    switch (_filter) {
      case 'video':
        return _entries.where((entry) => entry.videoExists).toList();
      case 'audio':
        return _entries.where((entry) => entry.audioExists).toList();
      default:
        return _entries;
    }
  }

  Future<String?> _thumbnailFor(RecordingArchiveEntry entry) {
    return _thumbnailFutures.putIfAbsent(entry.videoPath, () async {
      try {
        final directory = Directory('${widget.rootPath}/.thumbnails');
        await directory.create(recursive: true);
        final outputPath =
            '${directory.path}${Platform.pathSeparator}${entry.id}.jpg';
        final file = File(outputPath);
        if (await file.exists() && await file.length() > 0) {
          return outputPath;
        }
        return await widget.exportService.createVideoThumbnail(
          videoPath: entry.videoPath,
          outputPath: outputPath,
        );
      } catch (_) {
        return null;
      }
    });
  }

  Future<void> _toggleAudio(RecordingArchiveEntry entry) async {
    if (!entry.audioExists) return;
    try {
      if (_playingAudioPath == entry.audioPath && _audioPlayer.playing) {
        await _audioPlayer.pause();
        return;
      }
      await _audioPlayer.stop();
      await _audioPlayer.setFilePath(entry.audioPath);
      if (!mounted) return;
      setState(() => _playingAudioPath = entry.audioPath);
      await _audioPlayer.play();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('پخش فایل صوتی ممکن نشد: $error')),
        );
      }
    }
  }

  Future<void> _showExportOptions(RecordingArchiveEntry entry) async {
    var includeVideo = entry.videoExists;
    var includeAudio = entry.audioExists;
    final selection = await showDialog<RecordingExportSelection>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF151B35),
          title: const Text('ذخیره ضبط'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: includeVideo,
                onChanged: entry.videoExists
                    ? (value) => setDialogState(() => includeVideo = value ?? false)
                    : null,
                title: const Text('ویدئو'),
                subtitle: Text(entry.videoExists ? 'ذخیره در گالری تصاویر' : 'فایل ویدئو موجود نیست'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: includeAudio,
                onChanged: entry.audioExists
                    ? (value) => setDialogState(() => includeAudio = value ?? false)
                    : null,
                title: const Text('صدا'),
                subtitle: Text(entry.audioExists ? 'ذخیره فایل M4A در پوشه Music' : 'فایل صوتی موجود نیست'),
              ),
              const SizedBox(height: 8),
              const Text(
                'با انتخاب هر دو، یک MP4 صدادار ساخته می‌شود. فایل‌های اصلی جداگانه در آرشیو باقی می‌مانند.',
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('انصراف'),
            ),
            FilledButton(
              onPressed: includeVideo || includeAudio
                  ? () => Navigator.pop(
                        dialogContext,
                        RecordingExportSelection(
                          includeVideo: includeVideo,
                          includeAudio: includeAudio,
                        ),
                      )
                  : null,
              child: const Text('ذخیره'),
            ),
          ],
        ),
      ),
    );
    if (selection != null) await _export(entry, selection);
  }

  Future<void> _export(
    RecordingArchiveEntry entry,
    RecordingExportSelection selection,
  ) async {
    if (_exporting) return;
    setState(() {
      _exporting = true;
      _error = null;
    });
    try {
      final kind = selection.outputKind;
      if (kind == RecordingExportKind.videoOnly) {
        await Gal.putVideo(entry.videoPath, album: 'Object Lock AI');
      } else if (kind == RecordingExportKind.audioOnly) {
        await widget.exportService.exportAudioToMusic(
          sourcePath: entry.audioPath,
          displayName: '${entry.id}.m4a',
        );
      } else if (kind == RecordingExportKind.muxedVideo) {
        final exportDirectory = Directory('${widget.rootPath}/exports');
        await exportDirectory.create(recursive: true);
        final outputPath = '${exportDirectory.path}${Platform.pathSeparator}${entry.id}-with-audio.mp4';
        final muxedPath = await widget.exportService.muxRecording(
          videoPath: entry.videoPath,
          audioPath: entry.audioPath,
          outputPath: outputPath,
          audioStartOffsetMs: entry.audioStartOffsetMs,
        );
        await Gal.putVideo(muxedPath, album: 'Object Lock AI');
      } else {
        throw StateError('حداقل یکی از ویدئو یا صدا باید انتخاب شود.');
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(switch (kind) {
            RecordingExportKind.videoOnly => 'ویدئوی بی‌صدا در گالری ذخیره شد.',
            RecordingExportKind.audioOnly => 'فایل صوتی در پوشه Music ذخیره شد.',
            RecordingExportKind.muxedVideo => 'ویدئوی صدادار در گالری ذخیره شد.',
            null => 'خروجی ساخته نشد.',
          }),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ذخیره خروجی ناموفق بود؛ فایل‌های اصلی حفظ شده‌اند. $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _formatDuration(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    final seconds = duration.inSeconds.remainder(60);
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  String _formatDateTime(DateTime? value) {
    if (value == null) return 'زمان ثبت نامشخص';
    final date = value.toLocal();
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    final hour = date.hour.toString().padLeft(2, '0');
    final minute = date.minute.toString().padLeft(2, '0');
    return '${date.year}/$month/$day  •  $hour:$minute';
  }

  Future<void> _deleteEntry(RecordingArchiveEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('حذف ضبط از آرشیو؟'),
        content: const Text(
          'ویدئو، صدای جداگانه و اطلاعات این ضبط حذف می‌شوند. '
          'این عملیات قابل بازگشت نیست.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('انصراف'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('حذف دائمی'),
          ),
        ],
      ),
    );
    if (confirmed != true || _deletingId != null) return;
    setState(() => _deletingId = entry.id);
    try {
      if (_playingAudioPath == entry.audioPath) {
        await _audioPlayer.stop();
        _playingAudioPath = null;
      }
      await widget.archive.delete(widget.rootPath, entry);
      final thumbnail = File(
        '${widget.rootPath}/.thumbnails/${entry.id}.jpg',
      );
      if (await thumbnail.exists()) await thumbnail.delete();
      _thumbnailFutures.remove(entry.videoPath);

      if (!mounted) return;
      await _loadArchive();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ضبط از آرشیو حذف شد.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('حذف ضبط ناموفق بود: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _deletingId = null);
    }
  }

  Future<void> _openVideo(RecordingArchiveEntry entry) async {
    if (!entry.videoExists) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _RecordingVideoDialog(path: entry.videoPath),
    );
  }

  @override
  void dispose() {
    unawaited(_playerStateSubscription?.cancel());
    unawaited(_audioPlayer.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFF090B20),
        appBar: AppBar(
          title: const Text('گالری ضبط‌ها'),
          backgroundColor: const Color(0xFF090B20),
          actions: [
            IconButton(
              onPressed: _loading || _exporting ? null : _loadArchive,
              icon: const Icon(Icons.refresh),
              tooltip: 'به‌روزرسانی',
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(child: Text(_error!, textAlign: TextAlign.center))
                : _entries.isEmpty
                    ? const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.video_library_outlined, size: 56, color: Color(0xFF20C6C1)),
                            const SizedBox(height: 14),
                            const Text('هنوز ضبطی در آرشیو وجود ندارد.', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 8),
                            const Text(
                              'پس از ضبط ویدئو یا صدا، فایل‌های اصلی به‌صورت خصوصی در این بخش نمایش داده می‌شوند.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.white54, height: 1.5),
                            ),
                          ],
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _loadArchive,
                        child: ListView.separated(
                          padding: const EdgeInsets.all(14),
                          itemCount: _visibleEntries.isEmpty
                              ? 2
                              : _visibleEntries.length + 1,
                          separatorBuilder: (_, __) => const SizedBox(height: 12),
                          itemBuilder: (context, index) {
                            if (index == 0) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(16),
                                    decoration: BoxDecoration(
                                      gradient: const LinearGradient(
                                        begin: Alignment.topRight,
                                        end: Alignment.bottomLeft,
                                        colors: [Color(0xFF1A2850), Color(0xFF11182F)],
                                      ),
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(color: const Color(0x3320C6C1)),
                                    ),
                                    child: Row(
                                      children: [
                                        const DecoratedBox(
                                          decoration: BoxDecoration(
                                            color: Color(0x2220C6C1),
                                            borderRadius: BorderRadius.all(Radius.circular(14)),
                                          ),
                                          child: SizedBox(
                                            width: 48,
                                            height: 48,
                                            child: Icon(Icons.video_library_outlined, color: Color(0xFF20C6C1), size: 25),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              const Text('آرشیو ضبط‌ها', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                                              const SizedBox(height: 4),
                                              Text(
                                                '${_entries.length} ضبط ذخیره‌شده  •  ${_formatBytes(_entries.fold<int>(0, (total, entry) => total + entry.videoSizeBytes + entry.audioSizeBytes))}',
                                                style: const TextStyle(fontSize: 11, color: Colors.white70),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      FilterChip(
                                        label: const Text('همه'),
                                        selected: _filter == 'all',
                                        onSelected: (_) => setState(() => _filter = 'all'),
                                      ),
                                      FilterChip(
                                        label: const Text('ویدئو'),
                                        selected: _filter == 'video',
                                        onSelected: (_) => setState(() => _filter = 'video'),
                                      ),
                                      FilterChip(
                                        label: const Text('صوت'),
                                        selected: _filter == 'audio',
                                        onSelected: (_) => setState(() => _filter = 'audio'),
                                      ),
                                    ],
                                  ),
                                ],
                              );
                            }
                            if (_visibleEntries.isEmpty) {
                              return const Padding(
                                padding: EdgeInsets.all(24),
                                child: Center(
                                  child: Text('در این دسته ضبطی وجود ندارد.'),
                                ),
                              );
                            }
                            final entry = _visibleEntries[index - 1];
                            final isPlaying = _playingAudioPath == entry.audioPath &&
                                _audioPlayer.playing;
                            return Card(
                              color: const Color(0xFF151B35),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(18),
                                side: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Row(
                                      children: [
                                        if (entry.videoExists)
                                          _VideoThumbnail(
                                            future: _thumbnailFor(entry),
                                          )
                                        else
                                          const Icon(
                                            Icons.graphic_eq,
                                            color: Color(0xFF20C6C1),
                                            size: 34,
                                          ),
                                        const SizedBox(width: 9),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                _formatDateTime(entry.recordedAt),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(fontWeight: FontWeight.w700),
                                              ),
                                              const SizedBox(height: 3),
                                              Text(
                                                '${entry.duration == null ? 'مدت نامشخص' : _formatDuration(entry.duration!)} • '
                                                '${_formatBytes(entry.videoSizeBytes + entry.audioSizeBytes)}',
                                                style: const TextStyle(fontSize: 11, color: Colors.white54),
                                              ),
                                            ],
                                          ),
                                        ),
                                        PopupMenuButton<String>(
                                          enabled: !_exporting && _deletingId == null,
                                          onSelected: (value) {
                                            if (value == 'delete') {
                                              unawaited(_deleteEntry(entry));
                                            }
                                          },
                                          itemBuilder: (_) => const [
                                            PopupMenuItem(
                                              value: 'delete',
                                              child: Text('حذف ضبط'),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 12),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: _MediaTile(
                                            icon: Icons.videocam_outlined,
                                            title: 'ویدئو',
                                            subtitle: entry.videoExists
                                                ? '${entry.videoPath.split(Platform.pathSeparator).last} • ${_formatBytes(entry.videoSizeBytes)}'
                                                : 'موجود نیست',
                                            available: entry.videoExists,
                                            onTap: entry.videoExists ? () => _openVideo(entry) : null,
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: _MediaTile(
                                            icon: Icons.graphic_eq,
                                            title: 'صدای جداگانه',
                                            subtitle: entry.audioExists
                                                ? 'M4A • ${_formatBytes(entry.audioSizeBytes)}'
                                                : 'موجود نیست',
                                            available: entry.audioExists,
                                            onTap: entry.audioExists ? () => _toggleAudio(entry) : null,
                                            trailing: entry.audioExists
                                                ? IconButton(
                                                    onPressed: _exporting ? null : () => _toggleAudio(entry),
                                                    icon: Icon(isPlaying ? Icons.pause_circle : Icons.play_circle),
                                                    color: const Color(0xFF20C6C1),
                                                  )
                                                : null,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 12),
                                    FilledButton.icon(
                                      onPressed: _exporting ? null : () => _showExportOptions(entry),
                                      icon: const Icon(Icons.save_alt),
                                      label: Text(_exporting ? 'در حال ذخیره…' : 'انتخاب و ذخیره خروجی'),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
        bottomNavigationBar: _exporting
            ? const LinearProgressIndicator(minHeight: 3)
            : null,
      );
}

class _VideoThumbnail extends StatelessWidget {
  const _VideoThumbnail({required this.future});

  final Future<String?> future;

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
        future: future,
        builder: (context, snapshot) => ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: 76,
            height: 76,
            color: const Color(0xFF0D132A),
            child: snapshot.data != null
                ? Image.file(
                    File(snapshot.data!),
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const Icon(
                      Icons.movie_outlined,
                      color: Color(0xFF20C6C1),
                    ),
                  )
                : const Icon(
                    Icons.movie_outlined,
                    color: Color(0xFF20C6C1),
                  ),
          ),
        ),
      );
}

class _MediaTile extends StatelessWidget {
  const _MediaTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.available,
    this.onTap,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool available;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFF0D132A),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: Row(
            children: [
              Icon(icon, color: available ? const Color(0xFF20C6C1) : Colors.white30),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: TextStyle(color: available ? Colors.white : Colors.white38)),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 10, color: Colors.white54),
                    ),
                  ],
                ),
              ),
              if (trailing != null) trailing!,
            ],
          ),
        ),
      );
}

class _RecordingVideoDialog extends StatefulWidget {
  const _RecordingVideoDialog({required this.path});

  final String path;

  @override
  State<_RecordingVideoDialog> createState() => _RecordingVideoDialogState();
}

class _RecordingVideoDialogState extends State<_RecordingVideoDialog> {
  late final VideoPlayerController _controller;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.file(File(widget.path));
    unawaited(_controller.initialize().then((_) {
      if (mounted) setState(() {});
    }).catchError((Object error) {
      if (mounted) setState(() => _error = error);
    }));
  }

  @override
  void dispose() {
    unawaited(_controller.dispose());
    super.dispose();
  }

  Future<void> _togglePlayback() async {
    if (_controller.value.isPlaying) {
      await _controller.pause();
    } else {
      await _controller.play();
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => Dialog(
        backgroundColor: const Color(0xFF090B20),
        insetPadding: const EdgeInsets.all(16),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_error != null)
                Text('پخش ویدئو ممکن نشد: $_error')
              else if (!_controller.value.isInitialized)
                const Padding(
                  padding: EdgeInsets.all(30),
                  child: CircularProgressIndicator(),
                )
              else ...[
                AspectRatio(
                  aspectRatio: _controller.value.aspectRatio,
                  child: VideoPlayer(_controller),
                ),
                VideoProgressIndicator(_controller, allowScrubbing: true),
                IconButton(
                  onPressed: _togglePlayback,
                  icon: Icon(
                    _controller.value.isPlaying ? Icons.pause_circle : Icons.play_circle,
                    size: 42,
                    color: const Color(0xFF20C6C1),
                  ),
                ),
              ],
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('بستن'),
              ),
            ],
          ),
        ),
      );
}
