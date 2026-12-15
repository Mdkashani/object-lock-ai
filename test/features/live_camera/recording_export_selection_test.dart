import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/features/recordings/recording_export_selection.dart';

void main() {
  group('RecordingExportSelection', () {
    test('defaults to exporting both video and audio', () {
      const selection = RecordingExportSelection.defaults();

      expect(selection.includeVideo, isTrue);
      expect(selection.includeAudio, isTrue);
      expect(selection.canExport, isTrue);
    });

    test('supports video-only export', () {
      const selection = RecordingExportSelection(
        includeVideo: true,
        includeAudio: false,
      );

      expect(selection.canExport, isTrue);
      expect(selection.outputKind, RecordingExportKind.videoOnly);
    });

    test('supports audio-only export', () {
      const selection = RecordingExportSelection(
        includeVideo: false,
        includeAudio: true,
      );

      expect(selection.canExport, isTrue);
      expect(selection.outputKind, RecordingExportKind.audioOnly);
    });

    test('combines both tracks when both are selected', () {
      const selection = RecordingExportSelection(
        includeVideo: true,
        includeAudio: true,
      );

      expect(selection.outputKind, RecordingExportKind.muxedVideo);
    });

    test('rejects an empty export selection', () {
      const selection = RecordingExportSelection(
        includeVideo: false,
        includeAudio: false,
      );

      expect(selection.canExport, isFalse);
      expect(selection.outputKind, isNull);
    });
  });
}
