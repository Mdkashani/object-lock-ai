import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'features/live_camera/camera_session_state.dart';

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

class _CameraHomeScreenState extends State<CameraHomeScreen>
    with WidgetsBindingObserver {
  final AudioRecorder _recorder = AudioRecorder();

  CameraController? _cameraController;
  List<CameraDescription> _cameras = [];
  CameraSessionState _cameraState = const CameraSessionState.idle();
  int _activeCameraIndex = 0;
  int _cameraGeneration = 0;

  bool _isRecording = false;
  bool _isBusy = false;
  String? _lastRecordingPath;
  String? _message;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initializeCamera());
  }

  Future<void> _initializeCamera({int? requestedIndex}) async {
    final generation = ++_cameraGeneration;
    final previous = _cameraController;
    _cameraController = null;
    if (previous != null) {
      await previous.dispose();
    }
    if (!mounted || generation != _cameraGeneration) return;

    setState(() {
      _cameraState = const CameraSessionState.initializing();
    });

    CameraController? candidate;
    try {
      if (_cameras.isEmpty) {
        _cameras = await availableCameras();
      }
      if (!mounted || generation != _cameraGeneration) return;

      if (_cameras.isEmpty) {
        setState(() {
          _cameraState =
              const CameraSessionState.unavailable('No camera was found.');
        });
        return;
      }

      var index = requestedIndex ??
          _cameras.indexWhere(
            (camera) => camera.lensDirection == CameraLensDirection.back,
          );
      if (index < 0 || index >= _cameras.length) index = 0;
      _activeCameraIndex = index;

      candidate = CameraController(
        _cameras[index],
        ResolutionPreset.high,
        enableAudio: false,
      );
      _cameraController = candidate;
      await candidate.initialize();

      if (!mounted || generation != _cameraGeneration) {
        await candidate.dispose();
        return;
      }
      setState(() {
        _cameraState = const CameraSessionState.ready();
      });
    } on CameraException catch (error) {
      if (candidate != null) {
        if (identical(_cameraController, candidate)) {
          _cameraController = null;
        }
        await candidate.dispose();
      }
      if (!mounted || generation != _cameraGeneration) return;

      final denied = error.code.toLowerCase().contains('denied') ||
          error.code.toLowerCase().contains('permission');
      setState(() {
        _cameraState = denied
            ? CameraSessionState.permissionDenied(error.description)
            : CameraSessionState.error(
                error.description ?? 'Camera initialization failed.',
              );
      });
    } catch (error) {
      if (candidate != null) {
        if (identical(_cameraController, candidate)) {
          _cameraController = null;
        }
        await candidate.dispose();
      }
      if (!mounted || generation != _cameraGeneration) return;
      setState(() {
        _cameraState = CameraSessionState.error(error.toString());
      });
    }
  }

  Future<void> _suspendCamera() async {
    ++_cameraGeneration;
    final controller = _cameraController;
    _cameraController = null;
    if (controller != null) {
      await controller.dispose();
    }
    if (mounted) {
      setState(() {
        _cameraState = const CameraSessionState.idle();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_cameraController == null) {
        unawaited(_initializeCamera());
      }
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_suspendCamera());
    }
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2 || !_cameraState.isReady) return;
    final nextIndex = (_activeCameraIndex + 1) % _cameras.length;
    await _initializeCamera(requestedIndex: nextIndex);
  }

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
    WidgetsBinding.instance.removeObserver(this);
    ++_cameraGeneration;
    final controller = _cameraController;
    _cameraController = null;
    if (controller != null) {
      unawaited(controller.dispose());
    }
    unawaited(_disposeRecorder());
    super.dispose();
  }

  Widget _buildCameraPreview() {
    final controller = _cameraController;
    if (_cameraState.isReady && controller != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: CameraPreview(controller),
      );
    }

    final isInitializing =
        _cameraState.status == CameraSessionStatus.initializing;
    final title = switch (_cameraState.status) {
      CameraSessionStatus.idle => 'Camera is paused',
      CameraSessionStatus.initializing => 'Starting camera…',
      CameraSessionStatus.permissionDenied => 'Camera permission required',
      CameraSessionStatus.unavailable => 'Camera unavailable',
      CameraSessionStatus.error => 'Camera could not start',
      CameraSessionStatus.ready => 'Camera ready',
    };

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF11152E),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFF343A60)),
      ),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isInitializing ? Icons.camera : Icons.no_photography_outlined,
            size: 52,
            color: const Color(0xFF20C6C1),
          ),
          const SizedBox(height: 14),
          Text(title, textAlign: TextAlign.center),
          if (_cameraState.message != null) ...[
            const SizedBox(height: 8),
            Text(
              _cameraState.message!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
          ],
          if (isInitializing) ...[
            const SizedBox(height: 16),
            const CircularProgressIndicator(),
          ] else if (_cameraState.canRetry) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => unawaited(_initializeCamera()),
              icon: const Icon(Icons.refresh),
              label: const Text('Retry camera'),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('OBJECT LOCK AI'),
          actions: [
            IconButton(
              tooltip: 'Switch camera',
              onPressed: _cameras.length > 1 && _cameraState.isReady
                  ? _switchCamera
                  : null,
              icon: const Icon(Icons.cameraswitch),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                flex: 6,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _buildCameraPreview(),
                      if (_cameraState.isReady)
                        Positioned(
                          left: 12,
                          top: 12,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.65),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 7,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.circle, color: Colors.greenAccent, size: 9),
                                  SizedBox(width: 7),
                                  Text('LIVE CAMERA'),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    const Icon(Icons.info_outline, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Live preview is active. Object detection is the next stage.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                flex: 4,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Icon(
                                _isRecording
                                    ? Icons.fiber_manual_record
                                    : Icons.mic_none,
                                color: _isRecording ? Colors.redAccent : null,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _isRecording
                                      ? 'MICROPHONE RECORDING ACTIVE'
                                      : 'Microphone recording is off',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Audio starts only when you press Start. '
                            'It is saved locally and is not synced to video yet.',
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: _isBusy
                                ? null
                                : (_isRecording
                                    ? _stopRecording
                                    : _startRecording),
                            icon: Icon(_isRecording ? Icons.stop : Icons.mic),
                            label: Text(
                              _isRecording
                                  ? 'Stop recording'
                                  : 'Start recording',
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
                ),
              ),
            ],
          ),
        ),
      );
}
