import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

void main() => runApp(const ObjectLockApp());

class ObjectLockApp extends StatelessWidget {
  const ObjectLockApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'OBJECT LOCK AI',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF20C6C1),
            brightness: Brightness.dark,
          ),
          scaffoldBackgroundColor: const Color(0xFF090B20),
          useMaterial3: true,
        ),
        home: const CameraHomeScreen(),
      );
}

class CameraHomeScreen extends StatefulWidget {
  const CameraHomeScreen({super.key});

  @override
  State<CameraHomeScreen> createState() => _CameraHomeScreenState();
}

class _CameraHomeScreenState extends State<CameraHomeScreen> {
  final AudioRecorder _recorder = AudioRecorder();
  bool _isRecording = false;
  bool _isBusy = false;
  String? _lastRecordingPath;
  String? _message;

  Future<void> _startRecording() async {
    if (_isBusy || _isRecording) return;
    setState(() {
      _isBusy = true;
      _message = null;
    });

    try {
      final hasPermission = await _recorder.hasPermission();
      if (!hasPermission) {
        throw Exception('Microphone permission was not granted.');
      }

      final directory = await getApplicationDocumentsDirectory();
      final audioDirectory = Directory('${directory.path}/recordings');
      await audioDirectory.create(recursive: true);
      final filePath =
          '${audioDirectory.path}/object-lock-${DateTime.now().millisecondsSinceEpoch}.m4a';

      await _recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc),
        path: filePath,
      );

      if (!mounted) return;
      setState(() {
        _isRecording = true;
        _lastRecordingPath = filePath;
        _message = 'Recording microphone audio on this device.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _message = 'Could not start recording: $error');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _stopRecording() async {
    if (_isBusy || !_isRecording) return;
    setState(() => _isBusy = true);
    try {
      final path = await _recorder.stop();
      if (!mounted) return;
      setState(() {
        _isRecording = false;
        _lastRecordingPath = path ?? _lastRecordingPath;
        _message = path == null
            ? 'Recording stopped. No file path was returned.'
            : 'Recording saved on this device.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _message = 'Could not stop recording: $error');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _disposeRecorder() async {
    if (_isRecording) await _recorder.stop();
    await _recorder.dispose();
  }

  @override
  void dispose() {
    unawaited(_disposeRecorder());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('OBJECT LOCK AI')),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.center_focus_strong, size: 72),
                const SizedBox(height: 20),
                const Text(
                  'Offline object detection and single-target tracking.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 32),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Icon(
                              _isRecording ? Icons.fiber_manual_record : Icons.mic_none,
                              color: _isRecording ? Colors.redAccent : null,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _isRecording
                                    ? 'MICROPHONE RECORDING ACTIVE'
                                    : 'Microphone recording is off',
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Audio is recorded only after you press Start. '
                          'The file stays in this app’s private storage.',
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: _isBusy
                                ? null
                                : (_isRecording ? _stopRecording : _startRecording),
                            icon: Icon(_isRecording ? Icons.stop : Icons.mic),
                            label: Text(_isRecording ? 'Stop recording' : 'Start recording'),
                          ),
                        ),
                        if (_isBusy) const LinearProgressIndicator(),
                        if (_message != null) ...[
                          const SizedBox(height: 12),
                          Text(_message!, textAlign: TextAlign.center),
                        ],
                        if (_lastRecordingPath != null) ...[
                          const SizedBox(height: 8),
                          const Text(
                            'Latest local file:',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          SelectableText(
                            _lastRecordingPath!,
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
