import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter_litert/flutter_litert.dart'
    show CameraFrameRotation, detectionSize, rotationForFrame;

import 'package:camera/camera.dart';
import 'package:gal/gal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'engines/detection/efficientdet_person_detector.dart';
import 'core/geometry/normalized_rect.dart';
import 'engines/motion/motion_analyzer.dart';
import 'engines/tracking/multi_person_tracker.dart';
import 'engines/tracking/template_object_tracker.dart';
import 'features/live_camera/camera_session_state.dart';
import 'features/live_camera/camera_operation_queue.dart';
import 'features/live_camera/camera_lifecycle_policy.dart';
import 'features/live_camera/frame_processing_gate.dart';
import 'features/live_camera/person_overlay_painter.dart';
import 'features/live_camera/person_selection.dart';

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
  final CameraOperationQueue _cameraOperations = CameraOperationQueue();
  final EfficientDetPersonDetector _personDetector = EfficientDetPersonDetector();
  final MultiPersonTracker _personTracker = MultiPersonTracker();
  final TemplateObjectTracker _objectTracker = TemplateObjectTracker();
  final FrameProcessingGate _frameGate = FrameProcessingGate();
  final FrameProcessingGate _motionFrameGate = FrameProcessingGate(
    minimumInterval: const Duration(milliseconds: 150),
  );
  final MotionAnalyzer _motionAnalyzer = MotionAnalyzer();
  final Stopwatch _frameClock = Stopwatch()..start();

  Future<void>? _processingFrame;
  List<TrackedPerson> _trackedPeople = const [];
  int? _selectedTrackId;
  NormalizedRect? _selectedTargetBox;
  bool _targetTrackingLost = false;
  CameraImage? _latestCameraFrame;
  Size? _detectionImageSize;
  String? _detectionMessage = 'Preparing on-device object detector…';
  String _motionMessage = 'Motion analysis is initializing.';
  int _detectionGeneration = 0;
  int _lastMotionUiUpdateMs = -1;

  CameraController? _cameraController;
  List<CameraDescription> _cameras = [];
  CameraSessionState _cameraState = const CameraSessionState.idle();
  int _activeCameraIndex = 0;
  int _cameraGeneration = 0;

  bool _isRecording = false;
  bool _isAudioPaused = false;
  bool _flashEnabled = false;
  double _zoomLevel = 1;
  double _minZoomLevel = 1;
  double _maxZoomLevel = 1;
  String? _cameraControlMessage;
  bool _isVideoRecording = false;
  bool _isVideoBusy = false;
  int _videoFramesReceived = 0;
  int _videoFramesProcessed = 0;
  int _videoFrameErrors = 0;
  bool _isBusy = false;
  String? _lastVideoPath;
  String? _videoMessage;
  String? _lastRecordingPath;
  String? _message;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initializeCamera());
  }

  Future<void> _initializeCamera({int? requestedIndex}) =>
      _cameraOperations.run(() => _initializeCameraNow(requestedIndex: requestedIndex));

  Future<void> _initializeCameraNow({int? requestedIndex}) async {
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
    _selectedTrackId = null;
    _selectedTargetBox = null;
    _targetTrackingLost = false;
    _objectTracker.clear();
    _latestCameraFrame = null;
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
      try {
        _minZoomLevel = await candidate.getMinZoomLevel();
        _maxZoomLevel = await candidate.getMaxZoomLevel();
        _zoomLevel = 1.0.clamp(_minZoomLevel, _maxZoomLevel).toDouble();
        await candidate.setZoomLevel(_zoomLevel);
      } catch (_) {
        _minZoomLevel = 1;
        _maxZoomLevel = 1;
        _zoomLevel = 1;
      }
      _flashEnabled = false;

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

  Future<void> _suspendCamera() => _cameraOperations.run(_suspendCameraNow);

  Future<void> _suspendCameraNow() async {
    if (_isVideoRecording) {
      await _stopVideoRecordingNow(resumeDetection: false);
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
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_cameraOperations.run(() async {
        final controller = _cameraController;
        if (mounted &&
            (controller == null || !controller.value.isInitialized)) {
          await _initializeCameraNow();
        }
      }));
    } else if (shouldSuspendCameraForLifecycleState(state)) {
      unawaited(_suspendCamera());
    }
  }

  Future<void> _ensurePersonDetector() async {
    if (_personDetector.isReady) return;
    if (mounted) {
      setState(() => _detectionMessage = 'Loading EfficientDet-Lite0 object model…');
    }
    try {
      await _personDetector.initialize();
      if (!mounted) return;
      setState(() {
        _detectionMessage = 'Live object detection is active.';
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
    int generation, {
    bool fromVideoRecording = false,
  }) {
    if (generation != _detectionGeneration ||
        !identical(controller, _cameraController) ||
        image.planes.isEmpty) {
      return;
    }

    _latestCameraFrame = image;
    if (fromVideoRecording) {
      _videoFramesReceived++;
      if (mounted && (_videoFramesReceived == 1 || _videoFramesReceived % 10 == 0)) {
        setState(() {});
      }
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
    final processing = _processPersonFrame(
      image,
      controller,
      generation,
      fromVideoRecording: fromVideoRecording,
    );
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
    int generation, {
    bool fromVideoRecording = false,
  }) async {
    try {
      final rotation = _frameRotation(image, controller);
      if (_selectedTargetBox != null && image.planes.isNotEmpty) {
        final plane = image.planes.first;
        final trackedRawTarget = _objectTracker.update(
          luma: plane.bytes,
          width: image.width,
          height: image.height,
          rowStride: plane.bytesPerRow,
          pixelStride: plane.bytesPerPixel ?? 1,
        );
        if (mounted && generation == _detectionGeneration) {
          setState(() {
            if (trackedRawTarget == null) {
              _targetTrackingLost = true;
            } else {
              _selectedTargetBox = _rawToDisplayRect(trackedRawTarget, rotation);
              _targetTrackingLost = false;
            }
          });
        }
      }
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
      if (fromVideoRecording) _videoFramesProcessed++;
      setState(() {
        _trackedPeople = tracked;
        _detectionImageSize = imageSize;
        _detectionMessage = tracked.isEmpty
            ? 'Live object detector active • no object detected in the latest frame.'
            : 'Live object detector active • ${tracked.length} object(s) tracked.';
      });
    } catch (error) {
      if (!mounted ||
          generation != _detectionGeneration ||
          !identical(controller, _cameraController)) {
        return;
      }
      if (fromVideoRecording) _videoFrameErrors++;
      setState(() {
        _detectionMessage = 'Detection frame failed: $error';
        if (fromVideoRecording) {
          _videoMessage = 'Video frames received: $_videoFramesReceived • analyzed: $_videoFramesProcessed • errors: $_videoFrameErrors';
        }
      });
    }
  }

  CameraFrameRotation? _frameRotation(
    CameraImage frame,
    CameraController controller,
  ) {
    return rotationForFrame(
      width: frame.width,
      height: frame.height,
      sensorOrientation: controller.description.sensorOrientation,
      isFrontCamera:
          controller.description.lensDirection == CameraLensDirection.front,
      deviceOrientation: controller.value.deviceOrientation,
    );
  }

  NormalizedRect _displayToRawRect(
    NormalizedRect rect,
    CameraFrameRotation? rotation,
  ) {
    return switch (rotation) {
      CameraFrameRotation.cw90 => NormalizedRect.fromLTRB(
          rect.top, 1 - rect.right, rect.bottom, 1 - rect.left),
      CameraFrameRotation.cw180 => NormalizedRect.fromLTRB(
          1 - rect.right, 1 - rect.bottom, 1 - rect.left, 1 - rect.top),
      CameraFrameRotation.cw270 => NormalizedRect.fromLTRB(
          1 - rect.bottom, rect.left, 1 - rect.top, rect.right),
      null => rect,
    };
  }

  NormalizedRect _rawToDisplayRect(
    NormalizedRect rect,
    CameraFrameRotation? rotation,
  ) {
    return switch (rotation) {
      CameraFrameRotation.cw90 => NormalizedRect.fromLTRB(
          1 - rect.bottom, rect.left, 1 - rect.top, rect.right),
      CameraFrameRotation.cw180 => NormalizedRect.fromLTRB(
          1 - rect.right, 1 - rect.bottom, 1 - rect.left, 1 - rect.top),
      CameraFrameRotation.cw270 => NormalizedRect.fromLTRB(
          rect.top, 1 - rect.right, rect.bottom, 1 - rect.left),
      null => rect,
    };
  }

  void _selectPersonAt(Offset position, Size viewSize) {
    final imageSize = _detectionImageSize;
    final frame = _latestCameraFrame;
    final controller = _cameraController;
    if (imageSize == null ||
        frame == null ||
        frame.planes.isEmpty ||
        controller == null ||
        !_cameraState.isReady) {
      return;
    }

    final isFrontCamera = _cameras.isNotEmpty &&
        _cameras[_activeCameraIndex].lensDirection == CameraLensDirection.front;
    final selectedPersonId = hitTestTrackedPerson(
      people: _trackedPeople,
      position: position,
      imageSize: imageSize,
      viewSize: viewSize,
      mirror: isFrontCamera,
    );
    TrackedPerson? selectedPerson;
    for (final person in _trackedPeople) {
      if (person.trackId == selectedPersonId) {
        selectedPerson = person;
        break;
      }
    }

    // Invert the same center-crop transform used by CameraPreview and the
    // overlay, then create a small ROI when the tap is not on a detected person.
    final scale = (viewSize.width / imageSize.width) >
            (viewSize.height / imageSize.height)
        ? viewSize.width / imageSize.width
        : viewSize.height / imageSize.height;
    final offsetX = (viewSize.width - imageSize.width * scale) / 2;
    final offsetY = (viewSize.height - imageSize.height * scale) / 2;
    var imageX = (position.dx - offsetX) / scale;
    final imageY = (position.dy - offsetY) / scale;
    if (isFrontCamera) imageX = imageSize.width - imageX;
    final normalizedX = (imageX / imageSize.width).clamp(0.0, 1.0).toDouble();
    final normalizedY = (imageY / imageSize.height).clamp(0.0, 1.0).toDouble();

    final selectedLabel = selectedPerson?.detection.label.toLowerCase();
    // Vehicle detections cover the whole vehicle. Use the actual tapped
    // sub-region instead, so a tap on a visible plate can lock the plate area
    // rather than the entire car. Other recognized objects use their model box.
    final useTapRegion = selectedPerson == null ||
        const {'car', 'truck', 'bus', 'motorcycle'}.contains(selectedLabel);
    final target = useTapRegion
        ? (() {
            final sidePixels = (imageSize.width < imageSize.height
                    ? imageSize.width
                    : imageSize.height) *
                (selectedPerson == null ? 0.16 : 0.08);
            final halfWidth = sidePixels / imageSize.width / 2;
            final halfHeight = sidePixels / imageSize.height / 2;
            return NormalizedRect.fromLTRB(
              normalizedX - halfWidth,
              normalizedY - halfHeight,
              normalizedX + halfWidth,
              normalizedY + halfHeight,
            );
          })()
        : selectedPerson.detection.box;

    final plane = frame.planes.first;
    final rawTarget = _displayToRawRect(target, _frameRotation(frame, controller));
    final locked = _objectTracker.select(
      luma: plane.bytes,
      width: frame.width,
      height: frame.height,
      rowStride: plane.bytesPerRow,
      pixelStride: plane.bytesPerPixel ?? 1,
      target: rawTarget,
    );
    setState(() {
      _selectedTrackId = selectedPersonId;
      _selectedTargetBox = locked == null
          ? null
          : _rawToDisplayRect(locked, _frameRotation(frame, controller));
      _targetTrackingLost = locked == null;
      _detectionMessage = locked == null
          ? 'Could not initialize visual lock. Tap a larger visible area.'
          : selectedPersonId == null
              ? 'Visual target locked. Tracking the tapped image region.'
              : 'Detected object and visual target locked • ID $selectedPersonId.';
    });
  }

  Future<void> _startVideoRecording() =>
      _cameraOperations.run(_startVideoRecordingNow);

  Future<void> _startVideoRecordingNow() async {
    final controller = _cameraController;
    if (_isVideoBusy || _isVideoRecording || controller == null ||
        !controller.value.isInitialized || controller.value.isRecordingVideo) {
      return;
    }
    setState(() {
      _isVideoBusy = true;
      _videoMessage = null;
    });
    try {
      await _stopPersonDetectionStream(controller: controller);
      _videoFramesReceived = 0;
      _videoFramesProcessed = 0;
      _videoFrameErrors = 0;
      _motionAnalyzer.reset();
      _motionFrameGate.reset();
      _lastMotionUiUpdateMs = -1;
      final generation = ++_detectionGeneration;
      _frameGate.reset();
      await controller.startVideoRecording(
        onAvailable: (image) {
          _handleCameraFrame(
            image,
            controller,
            generation,
            fromVideoRecording: true,
          );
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
        if (!_isVideoRecording) await _startPersonDetectionStream();
      }
    }
  }

  Future<void> _stopVideoRecording({bool resumeDetection = true}) =>
      _cameraOperations.run(() => _stopVideoRecordingNow(resumeDetection: resumeDetection));

  Future<void> _stopVideoRecordingNow({bool resumeDetection = true}) async {
    final controller = _cameraController;
    if (_isVideoBusy || !_isVideoRecording || controller == null) return;
    setState(() => _isVideoBusy = true);
    try {
      final temporaryFile = await controller.stopVideoRecording();
      await _stopPersonDetectionStream(controller: controller);
      final directory = await getApplicationDocumentsDirectory();
      final videoDirectory = Directory('${directory.path}/recordings/videos');
      await videoDirectory.create(recursive: true);
      final destination = '${videoDirectory.path}/object-lock-${DateTime.now().millisecondsSinceEpoch}.mp4';
      final savedFile = await File(temporaryFile.path).copy(destination);
      if (!await savedFile.exists() || await savedFile.length() == 0) {
        throw FileSystemException('Recorded video is missing or empty.', savedFile.path);
      }
      var galleryMessage = 'Video saved locally, but not yet added to Gallery.';
      try {
        await Gal.putVideo(savedFile.path, album: 'Object Lock AI');
        galleryMessage = 'Video saved to the Object Lock AI album in Gallery.';
      } catch (galleryError) {
        galleryMessage = 'Video saved inside the app, but Gallery export failed: $galleryError';
      }
      try {
        await File(temporaryFile.path).delete();
      } on FileSystemException {
        // The camera plugin may already have moved or removed its cache file.
      }
      if (!mounted) return;
      setState(() {
        _isVideoRecording = false;
        _lastVideoPath = savedFile.path;
        _videoMessage = galleryMessage;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _videoMessage = 'Could not save video: $error');
    } finally {
      if (mounted) {
        setState(() {
          _isVideoBusy = false;
          _isVideoRecording = false;
        });
        if (resumeDetection) await _startPersonDetectionStream();
      }
    }
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2 || !_cameraState.isReady) return;
    final nextIndex = (_activeCameraIndex + 1) % _cameras.length;
    await _cameraOperations.run(() async {
      if (!mounted || !_cameraState.isReady || _isVideoRecording || _isVideoBusy) {
        return;
      }
      await _initializeCameraNow(requestedIndex: nextIndex);
    });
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
        _isAudioPaused = false;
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
        _isAudioPaused = false;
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

  Future<void> _pauseOrResumeRecording() async {
    if (_isBusy || !_isRecording) return;
    setState(() => _isBusy = true);
    try {
      if (_isAudioPaused) { await _recorder.resume(); } else { await _recorder.pause(); }
      if (!mounted) return;
      setState(() => _isAudioPaused = !_isAudioPaused);
    } catch (error) {
      if (mounted) setState(() => _message = 'Could not change microphone state: $error');
    } finally { if (mounted) setState(() => _isBusy = false); }
  }

  Future<void> _setZoom(double value) async {
    final controller = _cameraController;
    if (controller == null || !_cameraState.isReady) return;
    final next = value.clamp(_minZoomLevel, _maxZoomLevel).toDouble();
    try {
      await controller.setZoomLevel(next);
      if (mounted) setState(() => _zoomLevel = next);
    } catch (error) {
      if (mounted) setState(() => _cameraControlMessage = 'Zoom unavailable: $error');
    }
  }

  Future<void> _stepZoom(double delta) => _setZoom(_zoomLevel + delta);

  Future<void> _toggleFlash() async {
    final controller = _cameraController;
    if (controller == null || !_cameraState.isReady) return;
    final next = !_flashEnabled;
    try {
      await controller.setFlashMode(next ? FlashMode.torch : FlashMode.off);
      if (mounted) setState(() { _flashEnabled = next; _cameraControlMessage = null; });
    } catch (error) {
      if (mounted) setState(() => _cameraControlMessage = 'Flash unavailable on this camera: $error');
    }
  }

  void _showCameraSettings() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF10152B),
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Camera settings', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 18),
              Row(children: [
                const Icon(Icons.zoom_in), const SizedBox(width: 12),
                Expanded(child: Slider(
                  min: _minZoomLevel,
                  max: _maxZoomLevel > _minZoomLevel ? _maxZoomLevel : _minZoomLevel + 0.01,
                  value: _zoomLevel.clamp(_minZoomLevel, _maxZoomLevel > _minZoomLevel ? _maxZoomLevel : _minZoomLevel + 0.01).toDouble(),
                  onChanged: _maxZoomLevel > _minZoomLevel ? (value) { setSheetState(() {}); unawaited(_setZoom(value)); } : null,
                )),
                Text('${_zoomLevel.toStringAsFixed(1)}×'),
              ]),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Torch / flash'), value: _flashEnabled,
                onChanged: (value) async { await _toggleFlash(); setSheetState(() {}); },
              ),
              if (_cameraControlMessage != null) Text(_cameraControlMessage!, style: const TextStyle(color: Colors.orangeAccent)),
              const SizedBox(height: 8),
              Text('Detection: ${_detectionMessage ?? 'Initializing'}', maxLines: 2, overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _disposeRecorder() async {
    if (_isRecording) await _recorder.stop();
    await _recorder.dispose();
  }

  Future<void> _disposeCameraResources(CameraController? controller) async {
    await _stopPersonDetectionStream(controller: controller);
    if (controller?.value.isRecordingVideo ?? false) {
      try {
        await controller!.stopVideoRecording();
      } catch (_) {
        // The camera plugin may already have stopped during teardown.
      }
    }
    await controller?.dispose();
    await _personDetector.dispose();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ++_cameraGeneration;
    final controller = _cameraController;
    _cameraController = null;
    unawaited(_cameraOperations.run(() => _disposeCameraResources(controller)));
    unawaited(_disposeRecorder());
    super.dispose();
  }

  Widget _buildCameraPreview() {
    final controller = _cameraController;
    if (_cameraState.isReady && controller != null) {
      return CameraPreview(controller);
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

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 180;
        final contentPadding = compact ? 8.0 : 16.0;
        final iconSize = compact ? 32.0 : 52.0;
        final titleGap = compact ? 6.0 : 14.0;
        final actionGap = compact ? 8.0 : 16.0;

        return Container(
          decoration: BoxDecoration(
            color: const Color(0xFF11152E),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFF343A60)),
          ),
          alignment: Alignment.center,
          padding: EdgeInsets.all(contentPadding),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isInitializing ? Icons.camera : Icons.no_photography_outlined,
                  size: iconSize,
                  color: const Color(0xFF20C6C1),
                ),
                SizedBox(height: titleGap),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  maxLines: compact ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (_cameraState.message != null) ...[
                  SizedBox(height: compact ? 4 : 8),
                  Text(
                    _cameraState.message!,
                    textAlign: TextAlign.center,
                    maxLines: compact ? 1 : 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70),
                  ),
                ],
                if (isInitializing) ...[
                  SizedBox(height: actionGap),
                  SizedBox(
                    width: compact ? 18 : 28,
                    height: compact ? 18 : 28,
                    child: const CircularProgressIndicator(strokeWidth: 2.5),
                  ),
                ] else if (_cameraState.canRetry) ...[
                  SizedBox(height: actionGap),
                  if (compact)
                    TextButton.icon(
                      onPressed: () => unawaited(_initializeCamera()),
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Retry'),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 32),
                      ),
                    )
                  else
                    FilledButton.icon(
                      onPressed: () => unawaited(_initializeCamera()),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry camera'),
                    ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _glassPanel(Widget child, {BorderRadius radius = const BorderRadius.all(Radius.circular(22))}) {
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xCC090B20),
            borderRadius: radius,
            border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
          ),
          child: child,
        ),
      ),
    );
  }

  Widget _glassIconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
    Color? color,
    bool prominent = false,
  }) {
    return _glassPanel(
      IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, color: color ?? Colors.white, size: prominent ? 28 : 23),
        padding: const EdgeInsets.all(10),
        constraints: BoxConstraints.tightFor(
          width: prominent ? 58 : 48,
          height: prominent ? 58 : 48,
        ),
      ),
      radius: BorderRadius.circular(prominent ? 29 : 18),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFF090B20),
        body: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, constraints) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (details) => _selectPersonAt(details.localPosition, constraints.biggest),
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
                                mirror: _cameras.isNotEmpty && _cameras[_activeCameraIndex].lensDirection == CameraLensDirection.front,
                                selectedTrackId: _selectedTrackId,
                                selectedTargetBox: _selectedTargetBox,
                                targetTrackingLost: _targetTrackingLost,
                              ),
                              child: const SizedBox.expand(),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 0, left: 0, right: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                  child: Row(
                    children: [
                      _glassPanel(
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.center_focus_strong, color: Color(0xFF20C6C1), size: 19),
                            SizedBox(width: 8),
                            Text('OBJECT LOCK AI', style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 0.8)),
                          ]),
                        ),
                        radius: BorderRadius.circular(18),
                      ),
                      const Spacer(),
                      _glassIconButton(
                        icon: Icons.cameraswitch, tooltip: 'Switch camera',
                        onPressed: _cameras.length > 1 && _cameraState.isReady && !_isVideoRecording ? _switchCamera : null,
                      ),
                      const SizedBox(width: 8),
                      _glassIconButton(
                        icon: Icons.settings, tooltip: 'Camera settings',
                        onPressed: _cameraState.isReady ? _showCameraSettings : null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 14, top: MediaQuery.paddingOf(context).top + 68,
              child: _glassPanel(
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.circle, size: 8, color: _cameraState.isReady ? Colors.greenAccent : Colors.orangeAccent),
                    const SizedBox(width: 7),
                    Text(_cameraState.isReady ? 'LIVE' : 'CAMERA \${_cameraState.status.name.toUpperCase()}',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                  ]),
                ),
                radius: BorderRadius.circular(16),
              ),
            ),
            Positioned(
              left: 10, right: 10, bottom: 0,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _glassPanel(
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(children: [
                            Expanded(child: Text(
                              _detectionMessage ?? 'Object detection is initializing.',
                              maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11, color: Colors.white70),
                            )),
                            if (_isVideoRecording)
                              const Text('● REC', style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w800)),
                          ]),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              _glassIconButton(
                                icon: _flashEnabled ? Icons.flash_on : Icons.flash_off,
                                tooltip: _flashEnabled ? 'Turn flash off' : 'Turn flash on',
                                onPressed: _cameraState.isReady ? _toggleFlash : null,
                                color: _flashEnabled ? const Color(0xFFE5B982) : null,
                              ),
                              _glassIconButton(
                                icon: Icons.zoom_out, tooltip: 'Zoom out',
                                onPressed: _zoomLevel > _minZoomLevel ? () => _stepZoom(-0.5) : null,
                              ),
                              _glassIconButton(
                                icon: _isVideoRecording ? Icons.stop : Icons.fiber_manual_record,
                                tooltip: _isVideoRecording ? 'Stop video' : 'Start video',
                                onPressed: _isVideoBusy || !_cameraState.isReady ? null : (_isVideoRecording ? _stopVideoRecording : _startVideoRecording),
                                color: Colors.redAccent, prominent: true,
                              ),
                              _glassIconButton(
                                icon: Icons.zoom_in, tooltip: 'Zoom in',
                                onPressed: _zoomLevel < _maxZoomLevel ? () => _stepZoom(0.5) : null,
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Container(height: 1, color: Colors.white.withValues(alpha: 0.12)),
                          const SizedBox(height: 6),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              _glassIconButton(
                                icon: _isRecording ? Icons.mic : Icons.mic_none,
                                tooltip: 'Start microphone recording',
                                onPressed: _isBusy || _isRecording ? null : _startRecording,
                                color: _isRecording ? Colors.redAccent : null,
                              ),
                              _glassIconButton(
                                icon: _isAudioPaused ? Icons.play_arrow : Icons.pause,
                                tooltip: _isAudioPaused ? 'Resume microphone recording' : 'Pause microphone recording',
                                onPressed: _isBusy || !_isRecording ? null : _pauseOrResumeRecording,
                              ),
                              _glassIconButton(
                                icon: Icons.stop_circle_outlined, tooltip: 'Stop microphone recording',
                                onPressed: _isBusy || !_isRecording ? null : _stopRecording,
                              ),
                            ],
                          ),
                          if (_videoMessage != null || _message != null || _cameraControlMessage != null) ...[
                            const SizedBox(height: 7),
                            Text(
                              _cameraControlMessage ?? _videoMessage ?? _message!,
                              maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 10, color: Colors.white70),
                            ),
                          ],
                          if (_isVideoRecording)
                            Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: Text(
                                'Frames: \${_videoFramesReceived}  •  analyzed: \${_videoFramesProcessed}  •  errors: \${_videoFrameErrors}',
                                style: const TextStyle(fontSize: 10, color: Colors.white60),
                              ),
                            ),
                          if (_lastVideoPath != null || _lastRecordingPath != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                _lastVideoPath != null ? 'Video saved • Gallery export attempted' : 'Audio file saved locally',
                                style: const TextStyle(fontSize: 10, color: Colors.white60),
                              ),
                            ),
                        ],
                      ),
                    ),
                    radius: BorderRadius.circular(26),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
}
