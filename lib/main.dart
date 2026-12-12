import 'dart:async';
import 'dart:io';

import 'package:flutter_litert/flutter_litert.dart'
    show detectionSize, rotationForFrame;

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'engines/detection/efficientdet_person_detector.dart';
import 'engines/motion/motion_analyzer.dart';
import 'engines/tracking/multi_person_tracker.dart';
import 'features/live_camera/camera_session_state.dart';
import 'features/live_camera/frame_processing_gate.dart';
import 'features/live_camera/person_overlay_painter.dart';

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

enum CameraMode { live, record }

class CameraHomeScreen extends StatefulWidget {
  const CameraHomeScreen({super.key});

  @override
  State<CameraHomeScreen> createState() => _CameraHomeScreenState();
}

class _CameraHomeScreenState extends State<CameraHomeScreen>
    with WidgetsBindingObserver {
  final AudioRecorder _recorder = AudioRecorder();
  final EfficientDetPersonDetector _personDetector = EfficientDetPersonDetector();
  final MultiPersonTracker _personTracker = MultiPersonTracker();
  final FrameProcessingGate _frameGate = FrameProcessingGate();
  final FrameProcessingGate _motionFrameGate = FrameProcessingGate(
    minimumInterval: const Duration(milliseconds: 150),
  );
  final MotionAnalyzer _motionAnalyzer = MotionAnalyzer();
  final Stopwatch _frameClock = Stopwatch()..start();

  Future<void>? _processingFrame;
  List<TrackedPerson> _trackedPeople = const [];
  Size? _detectionImageSize;
  String? _detectionMessage = 'Preparing on-device person detector…';
  String _motionMessage = 'Motion analysis is initializing.';
  int _detectionGeneration = 0;
  int _lastMotionUiUpdateMs = -1;

  CameraController? _cameraController;
  List<CameraDescription> _cameras = [];
  CameraSessionState _cameraState = const CameraSessionState.idle();
  int _activeCameraIndex = 0;
  int _cameraGeneration = 0;

  CameraMode _mode = CameraMode.live;
  bool _isRecording = false;
  bool _isVideoRecording = false;
  bool _isVideoBusy = false;
  bool _isBusy = false;
  bool _isSuspending = false;
  Future<void>? _videoOperation;
  Future<void>? _audioOperation;
  bool _resumeVideoAfterLifecycle = false;
  bool _resumeRequested = false;
  bool _resumeInProgress = false;
  String? _lastVideoPath;
  String? _videoMessage;
  String? _lastRecordingPath;
  String? _message;

  bool get _modeLocked => _isBusy || _isVideoBusy || _isRecording || _isVideoRecording;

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
      await _stopPersonDetectionStream(controller: previous);
      await previous.dispose();
    }
    _personTracker.reset();
    _motionAnalyzer.reset();
    _motionFrameGate.reset();
    _lastMotionUiUpdateMs = -1;
    _trackedPeople = const [];
    _detectionImageSize = null;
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
        imageFormatGroup: ImageFormatGroup.yuv420,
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
      await _ensurePersonDetector();
      if (!mounted ||
          generation != _cameraGeneration ||
          !identical(candidate, _cameraController)) {
        return;
      }
      await _startPersonDetectionStream();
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
    if (_isSuspending) return;
    _isSuspending = true;
    try {
      final pendingVideoOperation = _videoOperation;
      if (pendingVideoOperation != null) await pendingVideoOperation;
      final pendingAudioOperation = _audioOperation;
      if (pendingAudioOperation != null) await pendingAudioOperation;

      // Preserve only an actively recording video session. On resume it is
      // finalized as one file and continued in a new MP4 segment.
      _resumeVideoAfterLifecycle = _isVideoRecording;
      if (_isRecording) {
        await _stopRecording();
        if (_isRecording) {
          // Make a second best-effort stop before the app loses foreground access.
          try {
            final path = await _recorder.stop();
            _isRecording = false;
            if (path != null) _lastRecordingPath = path;
            if (mounted) {
              setState(() => _message =
                  'Microphone recording stopped during app suspension.');
            }
          } catch (error) {
            _isRecording = false;
            if (mounted) {
              setState(() => _message =
                  'Microphone stop failed during suspension: $error');
            }
          }
        }
      }
      if (_isVideoRecording) {
        await _stopVideoRecording(resumeDetection: false);
        if (_isVideoRecording) {
          // Do not claim a failed segment can be resumed as a valid MP4.
          _resumeVideoAfterLifecycle = false;
          _isVideoRecording = false;
          if (mounted) {
            setState(() => _videoMessage =
                'Video finalization failed; this segment may be incomplete.');
          }
        }
      }
      final controller = _cameraController;
      await _stopPersonDetectionStream(controller: controller);
      ++_cameraGeneration;
      _cameraController = null;
      if (controller != null) {
        await controller.dispose();
      }
      if (mounted) {
        setState(() {
          _cameraState = const CameraSessionState.idle();
          _trackedPeople = const [];
          _detectionImageSize = null;
        });
      }
    } finally {
      _isSuspending = false;
      if (_resumeRequested && mounted) {
        _resumeRequested = false;
        unawaited(_resumeAfterLifecycle());
      }
    }
  }

  Future<void> _resumeAfterLifecycle() async {
    if (!mounted || _resumeInProgress) return;
    if (_isSuspending) {
      _resumeRequested = true;
      return;
    }
    _resumeInProgress = true;
    try {
      if (_cameraController == null) {
        await _initializeCamera();
      }
      if (!mounted || !_cameraState.isReady) return;
      if (_resumeVideoAfterLifecycle && _mode == CameraMode.record) {
        _resumeVideoAfterLifecycle = false;
        await _startVideoRecording();
      } else {
        _resumeVideoAfterLifecycle = false;
      }
    } finally {
      _resumeInProgress = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_resumeAfterLifecycle());
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_suspendCamera());
    }
  }

  Future<void> _ensurePersonDetector() async {
    if (_personDetector.isReady) return;
    if (mounted) {
      setState(() => _detectionMessage = 'Loading EfficientDet-Lite0 model…');
    }
    try {
      await _personDetector.initialize();
      if (!mounted) return;
      setState(() {
        _detectionMessage = 'Live person detection is active.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _detectionMessage = 'Person detector unavailable: $error';
      });
    }
  }

  Future<void> _startPersonDetectionStream() async {
    final controller = _cameraController;
    if (controller == null ||
        !controller.value.isInitialized ||
        !_personDetector.isReady ||
        controller.value.isStreamingImages ||
        _isVideoRecording) {
      return;
    }

    _frameGate.reset();
    final generation = ++_detectionGeneration;
    try {
      await controller.startImageStream((image) {
        _handleCameraFrame(image, controller, generation);
      });
    } catch (error) {
      if (!mounted || generation != _detectionGeneration) return;
      setState(() => _detectionMessage = 'Camera image stream failed: $error');
    }
  }

  void _handleCameraFrame(
    CameraImage image,
    CameraController controller,
    int generation,
  ) {
    if (generation != _detectionGeneration ||
        !identical(controller, _cameraController) ||
        image.planes.isEmpty) {
      return;
    }

    final nowMs = _frameClock.elapsedMilliseconds;
    if (_motionFrameGate.tryStart(nowMs)) {
      try {
        final lumaPlane = image.planes.first;
        final motion = _motionAnalyzer.analyze(
          width: image.width,
          height: image.height,
          luma: lumaPlane.bytes,
          rowStride: lumaPlane.bytesPerRow,
          pixelStride: lumaPlane.bytesPerPixel ?? 1,
        );
        if (mounted &&
            (nowMs - _lastMotionUiUpdateMs >= 250 ||
                _lastMotionUiUpdateMs < 0)) {
          _lastMotionUiUpdateMs = nowMs;
          setState(() {
            _motionMessage = motion.isGlobalChange
                ? 'Broad scene change • ${(motion.changedRatio * 100).round()}% of sampled pixels'
                : motion.isMotion
                    ? 'Visual motion detected • ${(motion.changedRatio * 100).round()}% changed'
                    : 'No significant visual motion';
          });
        }
      } catch (error) {
        if (mounted) {
          setState(() => _motionMessage = 'Motion analysis unavailable: $error');
        }
      } finally {
        _motionFrameGate.complete();
      }
    }

    final timestampMs = _frameClock.elapsedMilliseconds;
    if (!_frameGate.tryStart(timestampMs)) return;
    final processing = _processPersonFrame(image, controller, generation);
    _processingFrame = processing;
    unawaited(processing.whenComplete(() {
      _frameGate.complete();
      if (identical(_processingFrame, processing)) {
        _processingFrame = null;
      }
    }));
  }

  Future<void> _stopPersonDetectionStream({
    CameraController? controller,
  }) async {
    final activeController = controller ?? _cameraController;
    ++_detectionGeneration;
    if (activeController != null &&
        activeController.value.isStreamingImages) {
      try {
        await activeController.stopImageStream();
      } catch (_) {
        // The controller may already be closing during lifecycle changes.
      }
    }
    final pending = _processingFrame;
    if (pending != null) await pending;
    _processingFrame = null;
    _frameGate.reset();
  }

  Future<void> _processPersonFrame(
    CameraImage image,
    CameraController controller,
    int generation,
  ) async {
    try {
      final camera = controller.description;
      final rotation = rotationForFrame(
        width: image.width,
        height: image.height,
        sensorOrientation: camera.sensorOrientation,
        isFrontCamera: camera.lensDirection == CameraLensDirection.front,
        deviceOrientation: controller.value.deviceOrientation,
      );
      final imageSize = detectionSize(
        width: image.width,
        height: image.height,
        rotation: rotation,
        maxDim: 640,
      );
      final detections = await _personDetector.detect(
        image,
        rotation: rotation,
      );
      if (!mounted ||
          generation != _detectionGeneration ||
          !identical(controller, _cameraController)) {
        return;
      }
      final tracked = _personTracker.update(
        detections,
        timestampMs: _frameClock.elapsedMilliseconds,
      );
      setState(() {
        _trackedPeople = tracked;
        _detectionImageSize = imageSize;
        _detectionMessage = tracked.isEmpty
            ? 'Live detector active • no person detected in the latest frame.'
            : 'Live detector active • ${tracked.length} person(s) tracked.';
      });
    } catch (error) {
      if (!mounted ||
          generation != _detectionGeneration ||
          !identical(controller, _cameraController)) {
        return;
      }
      setState(() => _detectionMessage = 'Detection frame failed: $error');
    }
  }

  Future<void> _startVideoRecording() async {
    if (_mode != CameraMode.record || _isRecording || _isBusy || _isSuspending) return;
    final controller = _cameraController;
    if (_isVideoBusy || _isVideoRecording || controller == null ||
        !controller.value.isInitialized || controller.value.isRecordingVideo) {
      return;
    }
    final operation = Completer<void>();
    _videoOperation = operation.future;
    setState(() {
      _isVideoBusy = true;
      _videoMessage = null;
    });
    try {
      await _stopPersonDetectionStream(controller: controller);
      _motionAnalyzer.reset();
      _motionFrameGate.reset();
      _lastMotionUiUpdateMs = -1;
      final generation = ++_detectionGeneration;
      _frameGate.reset();
      await controller.startVideoRecording(
        onAvailable: (image) {
          _handleCameraFrame(image, controller, generation);
        },
      );
      if (!mounted) return;
      setState(() {
        _isVideoRecording = true;
        _videoMessage = 'Video recording is active. No microphone audio is captured.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _videoMessage = 'Could not start video: $error');
    } finally {
      if (mounted) {
        setState(() => _isVideoBusy = false);
        if (!_isVideoRecording && !_isSuspending) unawaited(_startPersonDetectionStream());
      }
      operation.complete();
      if (identical(_videoOperation, operation.future)) _videoOperation = null;
    }
  }

  Future<void> _stopVideoRecording({bool resumeDetection = true}) async {
    final controller = _cameraController;
    if (_isVideoBusy || !_isVideoRecording || controller == null) return;
    final operation = Completer<void>();
    _videoOperation = operation.future;
    setState(() => _isVideoBusy = true);
    try {
      final temporaryFile = await controller.stopVideoRecording();
      // The camera has stopped recording even if later file persistence fails.
      if (mounted) setState(() => _isVideoRecording = false);
      await _stopPersonDetectionStream(controller: controller);
      final directory = await getApplicationDocumentsDirectory();
      final videoDirectory = Directory('${directory.path}/recordings/videos');
      await videoDirectory.create(recursive: true);
      final destination = '${videoDirectory.path}/object-lock-${DateTime.now().millisecondsSinceEpoch}.mp4';
      final savedFile = await File(temporaryFile.path).copy(destination);
      try {
        await File(temporaryFile.path).delete();
      } on FileSystemException {
        // The camera plugin may already have moved or removed its cache file.
      }
      if (!mounted) return;
      setState(() {
        _isVideoRecording = false;
        _lastVideoPath = savedFile.path;
        _videoMessage = 'Video saved locally as MP4.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _videoMessage = 'Could not save video: $error');
    } finally {
      if (mounted) {
        setState(() {
          _isVideoBusy = false;
        });
        if (resumeDetection && !_isSuspending && !_isVideoRecording) {
          unawaited(_startPersonDetectionStream());
        }
      }
      operation.complete();
      if (identical(_videoOperation, operation.future)) _videoOperation = null;
    }
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2 || !_cameraState.isReady || _isVideoRecording || _isVideoBusy || _videoOperation != null) return;
    final nextIndex = (_activeCameraIndex + 1) % _cameras.length;
    await _initializeCamera(requestedIndex: nextIndex);
  }

  Future<void> _startRecording() async {
    if (_mode != CameraMode.live || _isVideoRecording || _isVideoBusy || _isBusy || _isRecording || _isSuspending) return;
    final operation = Completer<void>();
    _audioOperation = operation.future;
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
      operation.complete();
      if (identical(_audioOperation, operation.future)) _audioOperation = null;
    }
  }

  Future<void> _stopRecording() async {
    if (_isBusy || !_isRecording) return;
    final operation = Completer<void>();
    _audioOperation = operation.future;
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
      operation.complete();
      if (identical(_audioOperation, operation.future)) _audioOperation = null;
    }
  }

  Future<void> _disposeRecorder() async {
    if (_isRecording) await _recorder.stop();
    await _recorder.dispose();
  }

  Future<void> _disposeCameraResources(CameraController? controller) async {
    await _stopPersonDetectionStream(controller: controller);
    await controller?.dispose();
    await _personDetector.dispose();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ++_cameraGeneration;
    final controller = _cameraController;
    _cameraController = null;
    unawaited(_disposeCameraResources(controller));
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
      padding: const EdgeInsets.all(16),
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
                      if (_cameraState.isReady && _detectionImageSize != null)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: CustomPaint(
                              painter: PersonOverlayPainter(
                                people: _trackedPeople,
                                imageSize: _detectionImageSize!,
                                mirror: _cameras.isNotEmpty &&
                                    _cameras[_activeCameraIndex].lensDirection ==
                                        CameraLensDirection.front,
                              ),
                              child: const SizedBox.expand(),
                            ),
                          ),
                        ),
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
                        '${_detectionMessage ?? 'On-device person detection is initializing.'}\n$_motionMessage',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    const Text('MODE'),
                    const SizedBox(width: 12),
                    ChoiceChip(
                      label: const Text('LIVE'),
                      selected: _mode == CameraMode.live,
                      onSelected: _modeLocked
                          ? null
                          : (_) => setState(() => _mode = CameraMode.live),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('RECORD'),
                      selected: _mode == CameraMode.record,
                      onSelected: _modeLocked
                          ? null
                          : (_) => setState(() => _mode = CameraMode.record),
                    ),
                  ],
                ),
              ),
              if (_mode == CameraMode.record)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.videocam,
                              color: _isVideoRecording ? Colors.redAccent : null,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _isVideoRecording
                                    ? 'VIDEO RECORDING ACTIVE'
                                    : 'VIDEO RECORDING OFF',
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                            if (_isVideoRecording)
                              const Text('● REC', style: TextStyle(color: Colors.redAccent)),
                          ],
                        ),
                        const SizedBox(height: 8),
                        const Text('Records silent MP4 video from the live camera and saves it locally.'),
                        const SizedBox(height: 10),
                        FilledButton.icon(
                          onPressed: _isVideoBusy || !_cameraState.isReady
                              ? null
                              : (_isVideoRecording ? _stopVideoRecording : _startVideoRecording),
                          icon: Icon(_isVideoRecording ? Icons.stop : Icons.fiber_manual_record),
                          label: Text(_isVideoRecording ? 'Stop video recording' : 'Start video recording'),
                        ),
                        if (_isVideoBusy) const LinearProgressIndicator(),
                        if (_videoMessage != null) ...[
                          const SizedBox(height: 8),
                          Text(_videoMessage!, textAlign: TextAlign.center),
                        ],
                        if (_lastVideoPath != null) ...[
                          const SizedBox(height: 6),
                          const Text('Latest saved MP4:'),
                          SelectableText(_lastVideoPath!, textAlign: TextAlign.center),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              if (_mode == CameraMode.live)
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
