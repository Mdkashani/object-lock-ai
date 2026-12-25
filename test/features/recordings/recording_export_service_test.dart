import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/features/recordings/recording_export_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('object_lock_ai/recording_export');
  late RecordingExportService service;
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    service = const RecordingExportService();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return '/exports/recording.mp4';
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('muxes the silent video with audio using the measured start offset', () async {
    final result = await service.muxRecording(
      videoPath: '/private/video.mp4',
      audioPath: '/private/audio.m4a',
      outputPath: '/private/muxed.mp4',
      audioStartOffsetMs: 240,
    );

    expect(result, '/exports/recording.mp4');
    expect(calls, hasLength(1));
    expect(calls.single.method, 'muxRecording');
    expect(calls.single.arguments, {
      'videoPath': '/private/video.mp4',
      'audioPath': '/private/audio.m4a',
      'outputPath': '/private/muxed.mp4',
      'audioStartOffsetMs': 240,
    });
  });

  test('preserves a negative audio start offset when audio began first', () async {
    await service.muxRecording(
      videoPath: '/private/video.mp4',
      audioPath: '/private/audio.m4a',
      outputPath: '/private/muxed.mp4',
      audioStartOffsetMs: -185,
    );

    expect(calls.single.method, 'muxRecording');
    expect(calls.single.arguments['audioStartOffsetMs'], -185);
  });

  test('exports the original audio track to the public Music collection', () async {
    final result = await service.exportAudioToMusic(
      sourcePath: '/private/audio.m4a',
      displayName: 'Object-Lock-clip.m4a',
    );

    expect(result, '/exports/recording.mp4');
    expect(calls.single.method, 'exportAudioToMusic');
    expect(calls.single.arguments, {
      'sourcePath': '/private/audio.m4a',
      'displayName': 'Object-Lock-clip.m4a',
    });
  });

  test('rejects a native response without an output path', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => null);

    await expectLater(
      service.muxRecording(
        videoPath: '/private/video.mp4',
        audioPath: '/private/audio.m4a',
        outputPath: '/private/muxed.mp4',
        audioStartOffsetMs: 0,
      ),
      throwsA(isA<StateError>()),
    );
  });
}
