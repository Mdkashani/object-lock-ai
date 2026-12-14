import 'dart:async';
import 'dart:io';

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
      final camera = controller.description;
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
                flex: 10,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: LayoutBuilder(
                    builder: (context, constraints) => GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (details) => _selectPersonAt(
                        details.localPosition,
                        constraints.biggest,
                      ),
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
                                selectedTrackId: _selectedTrackId,
                                selectedTargetBox: _selectedTargetBox,
                                targetTrackingLost: _targetTrackingLost,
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
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(8),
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
                        if (_isVideoRecording || _videoFramesReceived > 0) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Frames received: $_videoFramesReceived • analyzed: $_videoFramesProcessed • errors: $_videoFrameErrors',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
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
              Flexible(
                flex: 1,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(8),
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
