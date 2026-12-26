import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:flutter_litert/flutter_litert.dart'
    show CameraFrameRotation, detectionSize, rotationForFrame;

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:share_plus/share_plus.dart';

import 'engines/detection/efficientdet_person_detector.dart';
import 'engines/detection/face_landmark_detector.dart';
import 'engines/detection/face_mask_detection_engine.dart';
import 'engines/detection/pose_detection_engine.dart';
import 'engines/identity/face_embedding_engine.dart';
import 'engines/identity/face_identity_repository.dart';
import 'engines/motion/motion_analyzer.dart';
import 'engines/motion/exercise_motion_analyzer.dart';
import 'engines/tracking/multi_person_tracker.dart';
import 'engines/tracking/camera_motion_estimator.dart';
import 'core/geometry/normalized_rect.dart';
import 'engines/tracking/object_reidentification.dart';
import 'features/live_camera/camera_session_state.dart';
import 'features/live_camera/camera_operation_queue.dart';
import 'features/live_camera/camera_lifecycle_policy.dart';
import 'features/live_camera/frame_processing_gate.dart';
import 'features/live_camera/person_overlay_painter.dart';
import 'features/live_camera/person_selection.dart';
import 'features/live_camera/pose_track_store.dart';
import 'features/live_camera/pose_motion_analyzer.dart';
import 'features/live_camera/pose_target_scheduler.dart';
import 'features/live_camera/face_track_identity_association.dart';
import 'features/live_camera/face_match_stability_gate.dart';
import 'features/live_camera/recording_session_paths.dart';
import 'features/recordings/recording_gallery_screen.dart';
import 'features/identity/face_identity_management_screen.dart';
import 'features/recordings/recording_session_finalizer.dart';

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
        builder: (context, child) => Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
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
  final FaceLandmarkDetector _faceLandmarkDetector = FaceLandmarkDetector();
  final FaceMaskDetectionEngine _faceMaskDetectionEngine = FaceMaskDetectionEngine();
  final FrameProcessingGate _maskFrameGate = FrameProcessingGate(
    minimumInterval: const Duration(milliseconds: 1600),
  );
  final FaceEmbeddingEngine _faceEmbeddingEngine = FaceEmbeddingEngine();
  final FaceIdentityRepository _faceIdentityRepository =
      FaceIdentityRepository(storage: FlutterSecureStringStore());
  final FrameProcessingGate _faceFrameGate = FrameProcessingGate(
    // Keep the expensive face/mask pipeline from starving object tracking.
    minimumInterval: const Duration(milliseconds: 1000),
  );
  final MultiPersonTracker _personTracker = MultiPersonTracker();
  final FaceMatchStabilityGate _faceMatchStabilityGate =
      FaceMatchStabilityGate(minimumConsecutiveFrames: 3);
  final Map<int, String> _namedObjectIdentityKeys = {};
  final FrameProcessingGate _frameGate = FrameProcessingGate();
  final FrameProcessingGate _motionFrameGate = FrameProcessingGate(
    minimumInterval: const Duration(milliseconds: 400),
  );
  final MotionAnalyzer _motionAnalyzer = MotionAnalyzer();
  final PoseDetectionEngine _poseDetectionEngine = PoseDetectionEngine();
  final PoseTrackStore _poseTrackStore = PoseTrackStore();
  final PoseMotionAnalyzer _poseMotionAnalyzer = PoseMotionAnalyzer();
  Timer? _poseExpiryTimer;
  final PoseTargetScheduler _poseTargetScheduler = PoseTargetScheduler();
  static const int _maxPoseTargetsPerFrame = 3;
  ExerciseProfile _exerciseProfile = ExerciseProfile.squat;
  late ExerciseMotionAnalyzer _exerciseAnalyzer =
      ExerciseMotionAnalyzer(profile: _exerciseProfile);
  final FrameProcessingGate _poseFrameGate = FrameProcessingGate(
    minimumInterval: const Duration(milliseconds: 250),
  );
  final CameraMotionEstimator _cameraMotionEstimator =
      CameraMotionEstimator();
  final Stopwatch _frameClock = Stopwatch()..start();

  Future<void>? _processingFrame;
  Future<void>? _faceProcessing;
  Future<void>? _poseProcessing;
  List<FaceLandmarkObservation> _faceLandmarks = const [];
  List<TrackedPerson> _trackedPeople = const [];
  final MultiTargetSelection _multiTargetSelection = MultiTargetSelection();
  final Map<int, String> _recognizedTrackNames = {};
  final Map<int, String> _trackIdentityIds = {};
  Size? _detectionImageSize;
  String? _detectionMessage = 'در حال آماده‌سازی تشخیص سوژه…';
  String _motionMessage = 'در حال راه‌اندازی تحلیل حرکت…';
  String _sportsMessage = 'تحلیل ورزشی غیرفعال است.';
  String _frameDiagnosticsMessage = 'هنوز ضبطی انجام نشده است.';
  bool _sportsAnalysisEnabled = false;
  String _faceLandmarkMessage = 'در حال راه‌اندازی تشخیص نقاط چهره…';
  String _faceIdentityMessage = 'در حال راه‌اندازی تطبیق هویت چهره…';
  String _maskMessage = 'در حال راه‌اندازی تشخیص ماسک…';
  List<FaceMaskObservation> _maskObservations = const [];
  List<FaceEmbeddingObservation> _latestFaceEmbeddings = const [];
  int _detectionGeneration = 0;
  int _lastMotionUiUpdateMs = -1;
  bool _showDiagnostics = false;

  CameraController? _cameraController;
  List<CameraDescription> _cameras = [];
  CameraSessionState _cameraState = const CameraSessionState.idle();
  int _activeCameraIndex = 0;
  int _cameraGeneration = 0;

  bool _isRecording = false;
  bool _automaticAudioRecording = true;
  RecordingSessionPaths? _activeRecordingSession;
  String? _lastAudioPath;
  bool _flashEnabled = false;
  double _zoomLevel = 1;
  double _minZoomLevel = 1;
  double _maxZoomLevel = 1;
  String? _cameraControlMessage;
  String? _focusStatusMessage;
  Offset? _focusIndicatorPosition;
  Timer? _focusIndicatorTimer;
  bool _isVideoRecording = false;
  bool _isVideoBusy = false;
  int _videoFramesReceived = 0;
  int _lastVideoFrameProcessedAtMs = -1;
  bool _trackingFrameStale = false;
  Timer? _recordingFrameWatchdog;
  int _videoFramesProcessed = 0;
  int _videoFrameErrors = 0;
  String? _lastVideoPath;
  String? _videoMessage;
  String? _lastRecordingPath;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _poseExpiryTimer = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) {
        final expired = _poseTrackStore.expireStale(
          nowMs: _frameClock.elapsedMilliseconds,
        );
        if (expired.isNotEmpty) {
          for (final trackId in expired) {
            _poseMotionAnalyzer.remove(trackId);
          }
          if (mounted) setState(() {});
        }
      },
    );
    unawaited(_initializeApp());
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
    _cameraMotionEstimator.reset();
    _motionFrameGate.reset();
    _poseFrameGate.reset();
    _exerciseAnalyzer.reset();
    _poseTargetScheduler.reset();
    _poseMotionAnalyzer.reset();
    _poseTrackStore.clear();
    _lastMotionUiUpdateMs = -1;
    _trackedPeople = const [];
    _multiTargetSelection.clear();
    _recognizedTrackNames.clear();
    _trackIdentityIds.clear();
    _namedObjectIdentityKeys.clear();
    _faceMatchStabilityGate.clear();
    _faceFrameGate.reset();
    _maskFrameGate.reset();
    _faceLandmarks = const [];
    _latestFaceEmbeddings = const [];
    _faceIdentityMessage = 'در حال راه‌اندازی تطبیق هویت چهره…';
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
              const CameraSessionState.unavailable('هیچ دوربینی روی دستگاه پیدا نشد.');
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
                error.description ?? 'راه‌اندازی دوربین ناموفق بود.',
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
      setState(() => _detectionMessage = 'در حال بارگذاری مدل تشخیص سوژه…');
    }
    try {
      await _personDetector.initialize();
      if (!mounted) return;
      setState(() {
        _detectionMessage = 'تشخیص زنده سوژه فعال است.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _detectionMessage = 'تشخیص سوژه در دسترس نیست: $error';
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
      setState(() => _detectionMessage = 'دریافت تصویر دوربین ناموفق بود: $error');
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

    if (fromVideoRecording) {
      _videoFramesReceived++;
      // A raw CameraX callback is not proof that detection is advancing.
      // Only a successful detector result clears the stale-overlay state.
      if (mounted &&
          (_videoFramesReceived == 1 || _videoFramesReceived % 10 == 0)) {
        setState(() {
          _frameDiagnosticsMessage =
              'فریم دریافتی: $_videoFramesReceived • تحلیل‌شده: $_videoFramesProcessed • خطا: $_videoFrameErrors';
        });
      }
    }

    final nowMs = _frameClock.elapsedMilliseconds;
    final lumaPlane = image.planes.first;
    if (_faceFrameGate.tryStart(nowMs)) {
      final faceProcessing = _processFaceFrame(
        image,
        controller,
        generation,
        frameTimestampMs: nowMs,
        fromVideoRecording: fromVideoRecording,
      );
      _faceProcessing = faceProcessing;
      unawaited(faceProcessing.whenComplete(() {
        _faceFrameGate.complete();
        if (identical(_faceProcessing, faceProcessing)) {
          _faceProcessing = null;
        }
      }));
    }
    if (_motionFrameGate.tryStart(nowMs)) {
      try {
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
                ? 'تغییر گسترده در صحنه • ${(motion.changedRatio * 100).round()}٪ از تصویر'
                : motion.isMotion
                    ? 'حرکت در تصویر تشخیص داده شد • ${(motion.changedRatio * 100).round()}٪ تغییر'
                    : 'حرکت قابل‌توجهی در تصویر دیده نشد';
          });
        }
      } catch (error) {
        if (mounted) {
          setState(() => _motionMessage = 'تحلیل حرکت در دسترس نیست: $error');
        }
      } finally {
        _motionFrameGate.complete();
      }
    }

    final timestampMs = _frameClock.elapsedMilliseconds;
    if (!_frameGate.tryStart(timestampMs)) return;
    var cameraMotion = const CameraMotionEstimate.unavailable();
    try {
      // Estimate only on frames accepted by the detector gate. Otherwise
      // skipped frames would reset the motion baseline and under-compensate
      // the larger displacement between successive tracked observations.
      cameraMotion = _cameraMotionEstimator.estimate(
        width: image.width,
        height: image.height,
        luma: lumaPlane.bytes,
        rowStride: lumaPlane.bytesPerRow,
        pixelStride: lumaPlane.bytesPerPixel ?? 1,
      );
    } catch (_) {
      // Camera-motion compensation is optional; detection must continue.
    }
    final uprightCameraMotion =
        cameraMotion.rotatedToUpright(_frameRotation(image, controller));
    final processing = _processPersonFrame(
      image,
      controller,
      generation,
      fromVideoRecording: fromVideoRecording,
      cameraMotionDx:
          uprightCameraMotion.isReliable ? uprightCameraMotion.dxNormalized : 0,
      cameraMotionDy:
          uprightCameraMotion.isReliable ? uprightCameraMotion.dyNormalized : 0,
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
    final pendingFaces = _faceProcessing;
    if (pendingFaces != null) await pendingFaces;
    _faceProcessing = null;
    final pendingPose = _poseProcessing;
    if (pendingPose != null) await pendingPose;
    _poseProcessing = null;
    _poseFrameGate.reset();
    _faceFrameGate.reset();
    _maskFrameGate.reset();
    _latestFaceEmbeddings = const [];
    _faceLandmarks = const [];
    _maskObservations = const [];
    _faceIdentityMessage = 'هویت چهره فقط هنگام فعال بودن پیش‌نمایش دوربین بررسی می‌شود.';
  }

  Future<void> _processFaceFrame(
    CameraImage image,
    CameraController controller,
    int generation, {
    required int frameTimestampMs,
    required bool fromVideoRecording,
  }) async {
    try {
      final rotation = _frameRotation(image, controller);
      final faces = await _faceLandmarkDetector.detect(image, rotation: rotation);
      List<FaceMaskObservation> maskObservations = _maskObservations;
      String? maskErrorMessage;
      var maskInferenceAttempted = false;
      if (_maskFrameGate.tryStart(_frameClock.elapsedMilliseconds)) {
        maskInferenceAttempted = true;
        try {
          if (!_faceMaskDetectionEngine.isInitialized) {
            await _faceMaskDetectionEngine.initialize();
          }
          maskObservations = await _faceMaskDetectionEngine.detect(
            image,
            rotation: rotation,
          );
        } catch (maskError) {
          maskObservations = const [];
          maskErrorMessage = 'تشخیص ماسک در دسترس نیست: $maskError';
        } finally {
          _maskFrameGate.complete();
        }
      }
      if (!mounted || generation != _detectionGeneration ||
          !identical(controller, _cameraController)) {
        return;
      }
      if (fromVideoRecording &&
          (_trackingFrameStale ||
              _frameClock.elapsedMilliseconds - frameTimestampMs >= 1500)) {
        return;
      }

      List<FaceEmbeddingObservation> embeddings = const [];
      String? identityErrorMessage;
      final identityCandidates = <FaceTrackIdentityCandidate>[];
      try {
        if (!_faceEmbeddingEngine.isInitialized) {
          await _faceEmbeddingEngine.initialize();
        }
        embeddings = await _faceEmbeddingEngine.extractFromCameraImage(
          image,
          rotation: rotation,
          maxDimension: 640,
        );
        final imageSize = detectionSize(
          width: image.width,
          height: image.height,
          rotation: rotation,
          maxDim: 640,
        );
        final personTracks = _trackedPeople
            .where((track) => track.detection.label.toLowerCase() == 'person')
            .toList(growable: false);
        for (final observation in embeddings) {
          final trackId = associateFaceToTrack(
            faceBounds: observation.bounds,
            imageSize: imageSize,
            tracks: personTracks,
          );
          if (trackId == null) {
            continue;
          }
          final matches = await _faceIdentityRepository.findMatches(
            observation.embedding,
            threshold: 0.34,
          );
          if (matches.isEmpty) {
            continue;
          }
          for (final match in matches) {
            identityCandidates.add(FaceTrackIdentityCandidate(
              trackId: trackId,
              identityId: match.record.id,
              displayName: match.record.name,
              similarity: match.similarity,
            ));
          }
        }
      } catch (identityError) {
        identityErrorMessage = 'تحلیل هویت در این فریم در دسترس نیست: $identityError';
      }
      if (!mounted || generation != _detectionGeneration ||
          !identical(controller, _cameraController)) {
        return;
      }

      final resolved = resolveUniqueFaceTrackIdentities(
        identityCandidates,
        minimumAmbiguityMargin: 0.08,
      );
      final resolvedTrackIds = resolved.keys.toSet();
      for (final track in _trackedPeople.where(
        (item) => item.detection.label.toLowerCase() == 'person',
      )) {
        if (!resolvedTrackIds.contains(track.trackId)) {
          _faceMatchStabilityGate.markMissing(track.trackId);
        }
      }
      final faceEvidenceTimestamp = _frameClock.elapsedMilliseconds;
      for (final entry in resolved.entries) {
        final nextTrack = _trackedPeople.where((track) => track.trackId == entry.key);
        if (nextTrack.isEmpty) {
          continue;
        }
        final candidate = entry.value;
        if (_trackIdentityIds[entry.key] != candidate.identityId &&
            !_faceMatchStabilityGate.observe(
              trackId: entry.key,
              identityId: candidate.identityId,
              timestampMs: faceEvidenceTimestamp,
            )) {
          continue;
        }
        for (final previous in _trackIdentityIds.entries.toList()) {
          if (previous.value != candidate.identityId ||
              previous.key == entry.key) {
            continue;
          }
          _multiTargetSelection.rebindLostTrack(
            previousTrackId: previous.key,
            nextTrackId: entry.key,
            nextBox: nextTrack.first.detection.box,
          );
          _trackIdentityIds.remove(previous.key);
          _recognizedTrackNames.remove(previous.key);
        }
        _trackIdentityIds[entry.key] = candidate.identityId;
        _recognizedTrackNames[entry.key] = 'احتمالاً ${candidate.displayName}';
      }

      final pointCount = faces.fold<int>(
        0, (total, face) => total + face.points.length,
      );
      setState(() {
        _faceLandmarks = faces;
        _maskObservations = maskObservations;
        _maskMessage = maskErrorMessage ??
            (maskInferenceAttempted
                ? maskObservations.isEmpty
                    ? 'تشخیص ماسک آزمایشی: چهره‌ای در این فریم شناسایی نشد.'
                    : 'تشخیص ماسک آزمایشی • ماسک: ${maskObservations.where((item) => item.status == FaceMaskStatus.mask).length} • بدون ماسک: ${maskObservations.where((item) => item.status == FaceMaskStatus.noMask).length}'
                : _maskMessage);
        _latestFaceEmbeddings = embeddings;
        _faceLandmarkMessage = faces.isEmpty
            ? 'در این فریم نقطه چهره‌ای شناسایی نشد.'
            : '${faces.length} چهره • $pointCount نقطه شاخص';
        _faceIdentityMessage = identityErrorMessage ??
            (embeddings.isEmpty
                ? faces.isEmpty
                    ? 'در این فریم چهره‌ای شناسایی نشد.'
                    : 'چهره شناسایی شد، اما الگوی تطبیق در دسترس نیست.'
                : resolved.isEmpty
                    ? '${embeddings.length} چهره • تطبیق هویت ثبت‌شده مطمئنی پیدا نشد.'
                    : 'تطبیق احتمالی: ${resolved.values.map((item) => item.displayName).join('، ')} • نیازمند تأیید انسانی');
      });
    } catch (error) {
      if (mounted && generation == _detectionGeneration &&
          identical(controller, _cameraController)) {
        setState(() {
          _faceLandmarkMessage = 'نقاط شاخص چهره در دسترس نیست: $error';
          _latestFaceEmbeddings = const [];
          _faceIdentityMessage = 'تحلیل هویت برای این فریم در دسترس نیست.';
        });
      }
    }
  }

  Future<void> _enrollCurrentFace({
    String? suggestedName,
    int? requiredTrackId,
  }) async {
    final imageSize = _detectionImageSize;
    final personTracks = _trackedPeople
        .where((track) => track.detection.label.toLowerCase() == 'person')
        .toList(growable: false);
    final eligible = requiredTrackId == null
        ? _latestFaceEmbeddings
        : imageSize == null
            ? const <FaceEmbeddingObservation>[]
            : _latestFaceEmbeddings.where((observation) =>
                associateFaceToTrack(
                  faceBounds: observation.bounds,
                  imageSize: imageSize,
                  tracks: personTracks,
                ) == requiredTrackId).toList(growable: false);
    if (eligible.length != 1) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(requiredTrackId == null
            ? 'برای ثبت، فقط یک چهره باید در تصویر باشد.'
            : 'برای ذخیره هویت این شخص، باید دقیقاً یک چهره به کادر انتخاب‌شده متصل باشد.'),
      ));
      return;
    }

    final nameController = TextEditingController(text: suggestedName ?? '');
    var consentGranted = false;
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            backgroundColor: const Color(0xFF151B35),
            title: const Text('ثبت هویت چهره'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  autofocus: true,
                  maxLength: 40,
                  onChanged: (_) => setDialogState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'نام فرد',
                    hintText: 'نامی برای شناسایی محلی',
                  ),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: consentGranted,
                  onChanged: (value) => setDialogState(
                    () => consentGranted = value ?? false,
                  ),
                  title: const Text(
                    'فرد حاضر رضایت داده است الگوی بیومتریک چهره‌اش فقط روی این دستگاه ذخیره شود.',
                    style: TextStyle(fontSize: 12),
                  ),
                  controlAffinity: ListTileControlAffinity.leading,
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('انصراف'),
              ),
              FilledButton(
                onPressed: consentGranted && nameController.text.trim().isNotEmpty
                    ? () => Navigator.pop(dialogContext, true)
                    : null,
                child: const Text('ثبت امن'),
              ),
            ],
          ),
        ),
      );
      if (accepted != true || !consentGranted) return;
      final observation = eligible.single;
      final normalizedName = nameController.text.trim();
      final id = 'face-${DateTime.now().microsecondsSinceEpoch}';
      await _faceIdentityRepository.enroll(
        id: id,
        name: normalizedName,
        embedding: observation.embedding,
        consentGranted: consentGranted,
      );
      if (!mounted) return;
      if (requiredTrackId != null) {
        _trackIdentityIds[requiredTrackId] = id;
        _recognizedTrackNames[requiredTrackId] = 'احتمالاً $normalizedName';
      }
      setState(() => _faceIdentityMessage =
          'هویت «$normalizedName» با رضایت ثبت شد.');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('الگوی چهره به‌صورت رمزگذاری‌شده ذخیره شد.')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ثبت هویت ناموفق بود: $error')),
        );
      }
    } finally {
      nameController.dispose();
    }
  }

  ObjectAppearanceSignature? _appearanceForDetection({
    required CameraImage image,
    required CameraFrameRotation? rotation,
    required NormalizedRect region,
    required Uint8List luma,
    required int rowStride,
    required int pixelStride,
  }) {
    var sourceRegion = region;
    if (rotation == CameraFrameRotation.cw90) {
      sourceRegion = NormalizedRect.fromLTRB(
        region.top,
        1 - region.right,
        region.bottom,
        1 - region.left,
      );
    } else if (rotation == CameraFrameRotation.cw180) {
      sourceRegion = NormalizedRect.fromLTRB(
        1 - region.right,
        1 - region.bottom,
        1 - region.left,
        1 - region.top,
      );
    } else if (rotation == CameraFrameRotation.cw270) {
      sourceRegion = NormalizedRect.fromLTRB(
        1 - region.bottom,
        region.left,
        1 - region.top,
        region.right,
      );
    }
    try {
      return ObjectAppearanceSignature.fromLuma(
        luma: luma,
        width: image.width,
        height: image.height,
        rowStride: rowStride,
        pixelStride: pixelStride,
        region: sourceRegion,
      );
    } on ArgumentError {
      return null;
    } on StateError {
      return null;
    }
  }

  Future<void> _processPersonFrame(
    CameraImage image,
    CameraController controller,
    int generation, {
    bool fromVideoRecording = false,
    double cameraMotionDx = 0,
    double cameraMotionDy = 0,
  }) async {
    try {
      final rotation = _frameRotation(image, controller);
      final imageSize = detectionSize(
        width: image.width,
        height: image.height,
        rotation: rotation,
        maxDim: 640,
      );
      final rawDetections = await _personDetector.detect(
        image,
        rotation: rotation,
      );
      if (!mounted ||
          generation != _detectionGeneration ||
          !identical(controller, _cameraController)) {
        return;
      }

      final lumaPlane = image.planes.first;
      final detections = rawDetections.map((detection) {
        if (detection.label.toLowerCase() == 'person') return detection;
        final appearance = _appearanceForDetection(
          image: image,
          rotation: rotation,
          region: detection.box,
          luma: lumaPlane.bytes,
          rowStride: lumaPlane.bytesPerRow,
          pixelStride: lumaPlane.bytesPerPixel ?? 1,
        );
        return PersonDetection(
          box: detection.box,
          confidence: detection.confidence,
          label: detection.label,
          appearance: appearance,
        );
      }).toList(growable: false);
      final frameTimestamp = _frameClock.elapsedMilliseconds;
      final tracked = _personTracker.update(
        detections,
        timestampMs: frameTimestamp,
        cameraMotionDx: cameraMotionDx,
        cameraMotionDy: cameraMotionDy,
      );
      // Keep tap hit-testing and detection boxes tied to the same analyzed frame.
      if (fromVideoRecording) _videoFramesProcessed++;

      // Every selected detector subject follows its own track ID independently.
      _multiTargetSelection.updateFromTracks(tracked);
      final selectedPoseIds = _multiTargetSelection.selectedTrackIds;
      _poseTrackStore.retainOnly(selectedPoseIds);
      _poseMotionAnalyzer.retainOnly(selectedPoseIds);
      _poseTrackStore.expireStale(nowMs: frameTimestamp);
      for (final current in tracked) {
        final identityKey = current.identityKey;
        if (identityKey == null ||
            current.detection.label.toLowerCase() == 'person') {
          continue;
        }
        final previousTracks = _namedObjectIdentityKeys.entries
            .where((entry) =>
                entry.value == identityKey && entry.key != current.trackId)
            .toList(growable: false);
        for (final previous in previousTracks) {
          final rebound = _multiTargetSelection.rebindLostTrack(
            previousTrackId: previous.key,
            nextTrackId: current.trackId,
            nextBox: current.detection.box,
          );
          if (rebound) {
            _namedObjectIdentityKeys.remove(previous.key);
            _namedObjectIdentityKeys[current.trackId] = identityKey;
          }
        }
      }
      final retainedTrackIds = <int>{
        ..._personTracker.activeTrackIds,
        ..._multiTargetSelection.lostTrackIds,
      };
      _faceMatchStabilityGate.retainOnly(retainedTrackIds);
      _exerciseAnalyzer.retainOnly(
        _multiTargetSelection.selectedTrackIds.intersection(retainedTrackIds),
      );
      _recognizedTrackNames.removeWhere(
        (trackId, _) => !retainedTrackIds.contains(trackId),
      );
      _trackIdentityIds.removeWhere(
        (trackId, _) => !retainedTrackIds.contains(trackId),
      );
      _namedObjectIdentityKeys.removeWhere(
        (trackId, _) => !retainedTrackIds.contains(trackId),
      );

      setState(() {
        _trackingFrameStale = false;
        _trackedPeople = tracked;
        _detectionImageSize = imageSize;
        _detectionMessage = tracked.isEmpty
            ? 'تشخیص زنده فعال است • در آخرین فریم سوژه‌ای دیده نشد.'
            : 'تشخیص زنده فعال است • ${tracked.length} سوژه در حال ردیابی است.';
        if (fromVideoRecording) {
          _lastVideoFrameProcessedAtMs = frameTimestamp;
          _frameDiagnosticsMessage =
              'فریم دریافتی: $_videoFramesReceived • تحلیل‌شده: $_videoFramesProcessed • خطا: $_videoFrameErrors';
        }
      });
      _schedulePoseAnalysis(
        image,
        controller,
        generation,
        tracked,
        frameTimestamp,
        fromVideoRecording: fromVideoRecording,
      );
    } catch (error) {
      if (!mounted ||
          generation != _detectionGeneration ||
          !identical(controller, _cameraController)) {
        return;
      }
      if (fromVideoRecording) _videoFrameErrors++;
      setState(() {
        _detectionMessage = 'پردازش فریم ناموفق بود: $error';
        if (fromVideoRecording) {
          _frameDiagnosticsMessage =
              'فریم دریافتی: $_videoFramesReceived • تحلیل‌شده: $_videoFramesProcessed • خطا: $_videoFrameErrors';
          _videoMessage = _frameDiagnosticsMessage;
        }
      });
    }
  }

  void _schedulePoseAnalysis(
    CameraImage image,
    CameraController controller,
    int generation,
    List<TrackedPerson> tracked,
    int timestampMs, {
    required bool fromVideoRecording,
  }) {
    if (!_poseFrameGate.tryStart(timestampMs)) return;
    final processing = _analyzeSelectedPose(
      image,
      controller,
      generation,
      tracked,
      timestampMs,
      fromVideoRecording: fromVideoRecording,
    );
    _poseProcessing = processing;
    unawaited(processing.whenComplete(() {
      _poseFrameGate.complete();
      if (identical(_poseProcessing, processing)) {
        _poseProcessing = null;
      }
    }));
  }

  Future<void> _analyzeSelectedPose(
    CameraImage image,
    CameraController controller,
    int generation,
    List<TrackedPerson> tracked,
    int timestampMs, {
    required bool fromVideoRecording,
  }) async {
    final selectedIds = _multiTargetSelection.selectedTrackIds;
    final targets = _poseTargetScheduler.select(
      tracked: tracked,
      selectedTrackIds: selectedIds,
      activeTrackId: _multiTargetSelection.activeTrackId,
      maxTargets: _maxPoseTargetsPerFrame,
    );
    if (targets.isEmpty) {
      // Keep selected LOST tracks' last pose only until PoseTrackStore's
      // independent 1.5s expiry. A single missed detector frame must not
      // erase every selected person's pose state at once.
      if (mounted) {
        setState(() {
          _sportsMessage = selectedIds.isEmpty
              ? 'یک یا چند شخص را برای تحلیل حرکات انتخاب کنید.'
              : 'در انتظار بازگشت اشخاص انتخاب‌شده؛ اسکلت‌های منقضی‌شده حذف می‌شوند.';
        });
      }
      return;
    }

    final rotation = _poseRotationDegrees(image, controller);
    final activeId = _multiTargetSelection.activeTrackId;
    var analyzed = 0;
    var failed = 0;
    for (final target in targets) {
      if (!mounted ||
          generation != _detectionGeneration ||
          !identical(controller, _cameraController)) {
        return;
      }
      final targetId = target.trackId;
      try {
        // Each person gets a separate ROI inference. The returned coordinates
        // are already mapped to the original frame and remain bound to targetId.
        final observation = await _poseDetectionEngine.detectForRegion(
          image,
          rotationDegrees: rotation,
          region: target.detection.box,
        );
        if (!mounted ||
            generation != _detectionGeneration ||
            !identical(controller, _cameraController)) {
          return;
        }
        final stillSelected =
            _multiTargetSelection.selectedTrackIds.contains(targetId);
        final current = _trackedPeople.where((p) => p.trackId == targetId);
        final currentTarget = current.isEmpty ? null : current.first;
        final frameIsFresh = !_trackingFrameStale &&
            isPoseFrameFresh(
              nowMs: _frameClock.elapsedMilliseconds,
              frameTimestampMs: timestampMs,
            );
        if (!stillSelected ||
            currentTarget == null ||
            !frameIsFresh ||
            observation == null ||
            _intersectionOverUnion(
                  observation.bounds,
                  currentTarget.detection.box,
                ) <
                0.12) {
          _poseTrackStore.remove(targetId);
          _poseMotionAnalyzer.remove(targetId);
          failed++;
          continue;
        }

        if (observation.landmarks.isEmpty) {
          _poseTrackStore.remove(targetId);
          _poseMotionAnalyzer.remove(targetId);
          failed++;
          continue;
        }
        final uprightAspectRatio = rotation == 90 || rotation == 270
            ? image.height / image.width
            : image.width / image.height;
        final motionMetrics = _poseMotionAnalyzer.analyze(
          trackId: targetId,
          timestampMs: timestampMs,
          landmarks: observation.landmarks,
          imageAspectRatio: uprightAspectRatio,
        );
        _poseTrackStore.update(
          trackId: targetId,
          timestampMs: timestampMs,
          landmarks: observation.landmarks,
          motion: motionMetrics,
        );
        analyzed++;
        if (_sportsAnalysisEnabled && targetId == activeId) {
          final result = _exerciseAnalyzer.analyze(
            trackId: targetId,
            timestampMs: timestampMs,
            landmarks: observation.landmarks,
            imageAspectRatio: uprightAspectRatio,
          );
          if (result.isValid) {
            _sportsMessage =
                '${_exerciseProfile.name} • ${result.repCount} تکرار • زاویه ${result.jointAngleDegrees!.round()}°';
          }
        }
      } catch (_) {
        // A failed inference invalidates only this person's overlay.
        _poseTrackStore.remove(targetId);
        _poseMotionAnalyzer.remove(targetId);
        failed++;
      }
    }

    if (!mounted) return;
    setState(() {
      if (!_sportsAnalysisEnabled) {
        _sportsMessage =
            'تحلیل حرکات مستقل فعال • ${_poseTrackStore.states.length} سوژه • موفق: $analyzed • ناموفق: $failed';
      } else if (analyzed == 0) {
        _sportsMessage =
            'برای سوژه‌های انتخاب‌شده نقاط مفصلی قابل‌اعتماد دریافت نشد.';
      }
    });
  }

  int _poseRotationDegrees(
    CameraImage frame,
    CameraController controller,
  ) {
    return switch (_frameRotation(frame, controller)) {
      CameraFrameRotation.cw90 => 90,
      CameraFrameRotation.cw180 => 180,
      CameraFrameRotation.cw270 => 270,
      null => 0,
    };
  }

  String _formatPoseAngle(double? angle) =>
      angle == null ? '—' : angle.round().toString() + '°';

  double _intersectionOverUnion(NormalizedRect a, NormalizedRect b) {
    final left = a.left > b.left ? a.left : b.left;
    final top = a.top > b.top ? a.top : b.top;
    final right = a.right < b.right ? a.right : b.right;
    final bottom = a.bottom < b.bottom ? a.bottom : b.bottom;
    if (right <= left || bottom <= top) return 0;
    final intersection = (right - left) * (bottom - top);
    final union = a.width * a.height + b.width * b.height - intersection;
    return union <= 0 ? 0 : intersection / union;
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

  Future<void> _focusCameraAt(Offset position, Size viewSize) async {
    final controller = _cameraController;
    final imageSize = _detectionImageSize;
    if (controller == null ||
        !controller.value.isInitialized ||
        !_cameraState.isReady ||
        imageSize == null) {
      return;
    }

    // CameraController.setFocusPoint expects coordinates on the displayed,
    // unaltered preview surface. Unlike detector hit-testing, do not mirror
    // front-camera coordinates here; the camera backend handles sensor mapping.
    final focusPoint = mapPreviewTapToNormalizedPoint(
      position: position,
      imageSize: imageSize,
      viewSize: viewSize,
    );
    if (focusPoint == null) return;

    _focusIndicatorTimer?.cancel();
    if (mounted) {
      setState(() {
        _focusIndicatorPosition = position;
        _focusStatusMessage = 'نقطه فوکوس انتخاب شد.';
      });
    }
    _focusIndicatorTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted) setState(() => _focusIndicatorPosition = null);
    });

    if (!controller.value.focusPointSupported) {
      if (mounted) {
        setState(() {
          _focusStatusMessage =
              'فوکوس نقطه‌ای در این دوربین پشتیبانی نمی‌شود؛ تشخیص و قفل سوژه فعال می‌ماند.';
        });
      }
      return;
    }

    try {
      await controller.setFocusMode(FocusMode.auto);
      await controller.setFocusPoint(focusPoint);
      if (!mounted || !identical(controller, _cameraController)) return;
      setState(() {
        _focusStatusMessage = 'فوکوس خودکار روی نقطه لمس‌شده تنظیم شد.';
      });
    } on CameraException catch (error) {
      if (!mounted || !identical(controller, _cameraController)) return;
      setState(() {
        _focusStatusMessage =
            'فوکوس نقطه‌ای توسط سخت‌افزار/درایور رد شد: ${error.description ?? error.code}';
      });
    } catch (error) {
      if (!mounted || !identical(controller, _cameraController)) return;
      setState(() => _focusStatusMessage = 'تنظیم فوکوس انجام نشد: $error');
    }
  }

  void _selectPersonAt(Offset position, Size viewSize) {
    final imageSize = _detectionImageSize;
    if (imageSize == null || !_cameraState.isReady) return;
    final isFrontCamera = _cameras.isNotEmpty &&
        _cameras[_activeCameraIndex].lensDirection == CameraLensDirection.front;
    final selectedId = hitTestTrackedPerson(
      people: _trackedPeople,
      position: position,
      imageSize: imageSize,
      viewSize: viewSize,
      mirror: isFrontCamera,
    );
    TrackedPerson? selected;
    for (final track in _trackedPeople) {
      if (track.trackId == selectedId) {
        selected = track;
        break;
      }
    }
    // Empty taps must not create artificial ROI targets.
    if (selected == null) {
      setState(() => _detectionMessage =
          'روی کادر یک شخص یا شیء تشخیص‌داده‌شده بزنید؛ لمس فضای خالی قفل ایجاد نمی‌کند.');
      return;
    }
    final isAlreadySelected =
        _multiTargetSelection.selectedTrackIds.contains(selected.trackId);
    if (!isAlreadySelected && !_multiTargetSelection.canAddMore) {
      setState(() => _detectionMessage =
          'برای حفظ نرخ تحلیل، حداکثر ${MultiTargetSelection.maximumSelectedTracks} سوژه را هم‌زمان انتخاب کنید.');
      return;
    }
    final isNowSelected = _multiTargetSelection.toggle(selected);
    setState(() {
      _detectionMessage = !isNowSelected
          ? 'انتخاب سوژه لغو شد • ${_multiTargetSelection.count} سوژه باقی مانده است.'
          : '${selected!.detection.label} انتخاب شد • ${_multiTargetSelection.count} سوژه مستقل در فهرست است.';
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
      _lastVideoPath = null;
      _lastAudioPath = null;
      _lastRecordingPath = null;
    });

    var microphonePermissionGranted = false;
    String? microphoneWarning;
    var audioStarted = false;
    var videoStartedOnPlatform = false;
    RecordingSessionPaths? session;
    try {
      final documents = await getApplicationDocumentsDirectory();
      final recordingsDirectory = Directory('${documents.path}/recordings');
      await Directory('${recordingsDirectory.path}/videos').create(recursive: true);
      session = RecordingSessionPaths.fromTimestamp(
        rootDirectory: recordingsDirectory.path,
        timestamp: DateTime.now().millisecondsSinceEpoch,
      );

      // Ask before video starts so a permission dialog cannot create a silent
      // opening segment in the video.
      if (_automaticAudioRecording) {
        try {
          microphonePermissionGranted = await _recorder.hasPermission();
          if (!microphonePermissionGranted) {
            microphoneWarning = 'مجوز میکروفون داده نشد؛ ویدئو بدون صدا ضبط می‌شود.';
          }
        } catch (error) {
          microphoneWarning = 'میکروفون در دسترس نیست؛ ضبط ویدئو بدون صدا ادامه می‌یابد: $error';
        }
      }

      await _stopPersonDetectionStream(controller: controller);
      _videoFramesReceived = 0;
      _videoFramesProcessed = 0;
      _videoFrameErrors = 0;
      _frameDiagnosticsMessage = 'در انتظار نخستین فریم ضبط…';
      _trackingFrameStale = false;
      _motionAnalyzer.reset();
      _cameraMotionEstimator.reset();
      _motionFrameGate.reset();
      _lastMotionUiUpdateMs = -1;
      final generation = ++_detectionGeneration;
      _frameGate.reset();
      final videoStartRequestedAt = DateTime.now();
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
      videoStartedOnPlatform = true;
      final videoStartCompletedAt = DateTime.now();
      final videoStartedAt = videoStartRequestedAt.add(
        Duration(
          milliseconds:
              videoStartCompletedAt.difference(videoStartRequestedAt).inMilliseconds ~/ 2,
        ),
      );

      DateTime? audioStartedAt;
      if (_automaticAudioRecording && microphonePermissionGranted) {
        try {
          await Directory('${recordingsDirectory.path}/audio').create(recursive: true);
          final audioStartRequestedAt = DateTime.now();
          await _recorder.start(
            const RecordConfig(encoder: AudioEncoder.aacLc),
            path: session.audioPath,
          );
          final audioStartCompletedAt = DateTime.now();
          audioStarted = true;
          _isRecording = true;
          audioStartedAt = audioStartRequestedAt.add(
            Duration(
              milliseconds:
                  audioStartCompletedAt.difference(audioStartRequestedAt).inMilliseconds ~/ 2,
            ),
          );
        } catch (error) {
          microphoneWarning = 'ویدئو در حال ضبط است، اما دریافت صدا ناموفق بود: $error';
          try {
            final partial = File(session.audioPath);
            if (await partial.exists()) await partial.delete();
          } catch (_) {
            // Keep the camera recording even if cleanup of a partial audio
            // file is not possible.
          }
        }
      }

      final metadata = <String, Object?>{
        'recordingId': session.id,
        'videoFile': session.videoPath,
        'audioFile': audioStarted ? session.audioPath : null,
        'videoStartedAt': videoStartedAt.toIso8601String(),
        'audioStartedAt': audioStartedAt?.toIso8601String(),
        'audioStartOffsetMs': audioStartedAt?.difference(videoStartedAt).inMilliseconds,
      };
      try {
        await File(session.metadataPath).writeAsString(jsonEncode(metadata));
      } catch (error) {
        microphoneWarning = [
          if (microphoneWarning != null) microphoneWarning,
          'اطلاعات ضبط ذخیره نشد: $error',
        ].join(' ');
      }

      if (!mounted) return;
      setState(() {
        _isVideoRecording = true;
        _isRecording = audioStarted;
        _trackingFrameStale = false;
        _lastVideoFrameProcessedAtMs = _frameClock.elapsedMilliseconds;
        _activeRecordingSession = session;
        _lastRecordingPath = audioStarted ? session?.audioPath : null;
        _videoMessage = microphoneWarning ??
            (audioStarted
                ? 'ویدئو و صدای جداگانه M4A در حال ضبط هستند.'
                : _automaticAudioRecording
                    ? 'ویدئو بدون صدای میکروفون در حال ضبط است.'
                    : 'ضبط ویدئو فعال است؛ ضبط صدا در تنظیمات غیرفعال شده است.');
      });
      _startRecordingFrameWatchdog();
    } catch (error) {
      _recordingFrameWatchdog?.cancel();
      _recordingFrameWatchdog = null;
      String? recoveredAudioPath;
      DateTime? recoveredAudioStoppedAt;
      if (audioStarted) {
        try {
          recoveredAudioPath = await _recorder.stop() ?? session?.audioPath;
          recoveredAudioStoppedAt = DateTime.now();
        } catch (_) {
          // The recorder may already have stopped after a platform failure.
        }
      }
      if (videoStartedOnPlatform && session != null) {
        try {
          final temporaryVideo = await controller.stopVideoRecording();
          final recovered = await const RecordingSessionFinalizer().finalize(
            session: session,
            temporaryVideoPath: temporaryVideo.path,
            audioPath: recoveredAudioPath,
            videoStoppedAt: DateTime.now(),
            audioStoppedAt: recoveredAudioStoppedAt,
          );
          _lastVideoPath = recovered.videoPath;
          _lastAudioPath = recovered.audioPath;
          _activeRecordingSession = null;
          try {
            await File(temporaryVideo.path).delete();
          } on FileSystemException {
            // The camera plugin may already have moved or removed its cache file.
          }
        } catch (recoveryError) {
          _videoMessage = 'شروع ضبط ناموفق بود و بازیابی کامل نشد: $recoveryError';
        }
      }
      if (!mounted) return;
      setState(() {
        _isRecording = false;
        _isVideoRecording = false;
        _activeRecordingSession = null;
        _videoMessage = 'شروع ضبط ویدئو ناموفق بود: $error';
      });
    } finally {
      if (mounted) {
        setState(() => _isVideoBusy = false);
        if (!_isVideoRecording) await _startPersonDetectionStream();
      }
    }
  }

  void _startRecordingFrameWatchdog() {
    _recordingFrameWatchdog?.cancel();
    _recordingFrameWatchdog = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) {
        if (!mounted || !_isVideoRecording || _trackingFrameStale) return;
        if (!isRecordingAnalysisStale(
          nowMs: _frameClock.elapsedMilliseconds,
          lastProcessedAtMs: _lastVideoFrameProcessedAtMs,
        )) {
          return;
        }
        setState(() {
          _trackingFrameStale = true;
          _faceLandmarks = const [];
          _maskObservations = const [];
          _latestFaceEmbeddings = const [];
          _faceIdentityMessage =
              'به‌دلیل توقف جریان فریم، نمایش اطلاعات چهره موقتاً متوقف شد.';
          _sportsMessage =
              'تحلیل ورزشی متوقف شد؛ تحلیل موفق فریم بیش از ۱٫۵ ثانیه به‌روز نشده است.';
          _frameDiagnosticsMessage =
              'تحلیل فریم متوقف شد • دریافتی: $_videoFramesReceived • تحلیل‌شده: $_videoFramesProcessed';
          _detectionMessage =
              'تحلیل فریم حین ضبط بیش از ۱٫۵ ثانیه به‌روز نشده؛ کادرهای قدیمی پنهان شدند.';
        });
      },
    );
  }

  Future<void> _stopVideoRecording({bool resumeDetection = true}) =>
      _cameraOperations.run(() => _stopVideoRecordingNow(resumeDetection: resumeDetection));

  Future<void> _stopVideoRecordingNow({bool resumeDetection = true}) async {
    final controller = _cameraController;
    if (_isVideoBusy || !_isVideoRecording || controller == null) return;
    setState(() => _isVideoBusy = true);
    _recordingFrameWatchdog?.cancel();
    _recordingFrameWatchdog = null;
    String? audioPath;
    String? audioWarning;
    DateTime? audioStoppedAt;
    try {
      final session = _activeRecordingSession;
      if (_isRecording) {
        try {
          audioPath = await _recorder.stop() ?? _lastRecordingPath;
          _isRecording = false;
          audioStoppedAt = DateTime.now();
          if (audioPath != null) {
            final audioFile = File(audioPath);
            if (!await audioFile.exists() || await audioFile.length() == 0) {
              audioWarning = 'فایل صوتی خالی است یا اعتبار آن تأیید نشد.';
              audioPath = null;
            }
          }
        } catch (error) {
          _isRecording = false;
          audioWarning = 'ویدئو ذخیره شد، اما نهایی‌سازی صدا ناموفق بود: $error';
        }
      }

      final temporaryFile = await controller.stopVideoRecording();
      await _stopPersonDetectionStream(controller: controller);
      if (session == null) {
        throw StateError('اطلاعات نشست ضبط پیدا نشد.');
      }
      final finalized = await const RecordingSessionFinalizer().finalize(
        session: session,
        temporaryVideoPath: temporaryFile.path,
        audioPath: audioPath,
        videoStoppedAt: DateTime.now(),
        audioStoppedAt: audioStoppedAt,
      );
      try {
        await File(temporaryFile.path).delete();
      } on FileSystemException {
        // The camera plugin may already have moved or removed its cache file.
      }
      if (!mounted) return;
      setState(() {
        _isVideoRecording = false;
        _isRecording = false;
        _lastVideoPath = finalized.videoPath;
        _lastAudioPath = finalized.audioPath;
        _lastRecordingPath = finalized.audioPath;
        _activeRecordingSession = null;
        _videoMessage = [
          if (finalized.videoPath != null) 'ویدئو در آرشیو داخلی ذخیره شد.',
          if (finalized.audioPath != null) 'فایل صوتی M4A جداگانه ذخیره شد.',
          if (finalized.videoPath == null) 'نهایی‌سازی ویدئو ناموفق بود.',
          if (finalized.audioPath == null) 'فایل صوتی ذخیره نشد.',
          if (audioWarning != null) audioWarning,
        ].join(' ');
      });
    } catch (error) {
      final session = _activeRecordingSession;
      if (session != null) {
        try {
          final recovered = await const RecordingSessionFinalizer().finalize(
            session: session,
            audioPath: audioPath ?? _lastRecordingPath,
            audioStoppedAt: audioStoppedAt,
          );
          _lastVideoPath = recovered.videoPath;
          _lastAudioPath = recovered.audioPath;
        } catch (_) {
          // Keep the original failure visible; no invalid archive entry is made.
        }
      }
      if (!mounted) return;
      setState(() {
        _isRecording = false;
        _activeRecordingSession = null;
        if (audioPath != null) _lastAudioPath = audioPath;
        _videoMessage = 'نهایی‌سازی ضبط ناموفق بود: $error';
      });
    } finally {
      if (_isRecording) {
        try {
          final path = await _recorder.stop();
          if (path != null) _lastAudioPath = path;
        } catch (_) {
          // Audio may already have been stopped by the platform.
        }
      }
      _isRecording = false;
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

  Future<void> _setZoom(double value) async {
    final controller = _cameraController;
    if (controller == null || !_cameraState.isReady) return;
    final next = value.clamp(_minZoomLevel, _maxZoomLevel).toDouble();
    try {
      await controller.setZoomLevel(next);
      if (mounted) setState(() => _zoomLevel = next);
    } catch (error) {
      if (mounted) setState(() => _cameraControlMessage = 'بزرگ‌نمایی در دسترس نیست: $error');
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
      if (mounted) setState(() => _cameraControlMessage = 'فلاش این دوربین در دسترس نیست: $error');
    }
  }

  Future<void> _renameSelectedTarget() async {
    final activeTrackId = _multiTargetSelection.activeTrackId;
    if (activeTrackId == null) return;
    final initialName = _multiTargetSelection.nameFor(activeTrackId) ?? '';
    final controller = TextEditingController(text: initialName);
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF151B35),
        title: const Text('نام‌گذاری سوژه'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 32,
          decoration: const InputDecoration(
            hintText: 'مثلاً: شخص اول، خودرو آبی',
          ),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('انصراف'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('ثبت نام'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || name == null || name.trim().isEmpty) return;
    final normalizedName = name.trim();
    if (!_multiTargetSelection.setName(activeTrackId, normalizedName)) return;
    TrackedPerson? selectedTrack;
    for (final track in _trackedPeople) {
      if (track.trackId == activeTrackId) {
        selectedTrack = track;
        break;
      }
    }
    if (selectedTrack != null &&
        selectedTrack.detection.label.toLowerCase() != 'person') {
      final identityKey = _personTracker.rememberIdentity(
        trackId: activeTrackId,
        displayName: normalizedName,
        timestampMs: _frameClock.elapsedMilliseconds,
      );
      if (identityKey != null) {
        _namedObjectIdentityKeys[activeTrackId] = identityKey;
      }
    }
    setState(() => _detectionMessage = 'سوژه انتخاب‌شده: $normalizedName');
    if (selectedTrack?.detection.label.toLowerCase() == 'person') {
      // Persistent face identity is stored only after explicit consent.
      await _enrollCurrentFace(
        suggestedName: normalizedName,
        requiredTrackId: activeTrackId,
      );
    }
  }

  Future<void> _openIdentityManagement() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FaceIdentityManagementScreen(
          repository: _faceIdentityRepository,
        ),
      ),
    );
  }

  Future<void> _openRecordingGallery() async {
    try {
      final documents = await getApplicationDocumentsDirectory();
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RecordingGalleryScreen(
            rootPath: '${documents.path}/recordings',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        setState(() => _videoMessage = 'بازکردن گالری ضبط‌ها ناموفق بود: $error');
      }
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
              const Text('تنظیمات دوربین', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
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
                title: const Text('چراغ‌قوه / فلاش'), value: _flashEnabled,
                onChanged: (value) async { await _toggleFlash(); setSheetState(() {}); },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('تحلیل حرکت ورزشی'),
                subtitle: const Text('پس از انتخاب یک شخص، زاویه مفصل و تکرار اسکوات، شنا یا جلو بازو را تحلیل می‌کند.'),
                value: _sportsAnalysisEnabled,
                onChanged: (_isVideoBusy) ? null : (enabled) {
                  setState(() {
                    _sportsAnalysisEnabled = enabled;
                    _exerciseAnalyzer.reset();
                    _sportsMessage = enabled
                        ? 'یک شخص را انتخاب کنید؛ تحلیل وضعیت بدن آغاز می‌شود.'
                        : 'تحلیل ورزشی غیرفعال است.';
                  });
                  setSheetState(() {});
                },
              ),
              DropdownButtonFormField<ExerciseProfile>(
                initialValue: _exerciseProfile,
                decoration: const InputDecoration(labelText: 'نوع تمرین'),
                items: const [
                  DropdownMenuItem(
                    value: ExerciseProfile.squat,
                    child: Text('اسکوات'),
                  ),
                  DropdownMenuItem(
                    value: ExerciseProfile.pushUp,
                    child: Text('شنا'),
                  ),
                  DropdownMenuItem(
                    value: ExerciseProfile.bicepCurl,
                    child: Text('جلو بازو'),
                  ),
                ],
                onChanged: (profile) {
                  if (profile == null) return;
                  setState(() {
                    _exerciseProfile = profile;
                    _exerciseAnalyzer = ExerciseMotionAnalyzer(profile: profile);
                    _sportsMessage = 'تمرین ${profile.name} انتخاب شد؛ حرکت کامل را اجرا کنید.';
                  });
                  setSheetState(() {});
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('ضبط خودکار صدای جداگانه'),
                subtitle: const Text('فایل صوتی M4A هم‌زمان ذخیره می‌شود؛ این گزینه از ضبط بعدی اعمال می‌شود.'),
                value: _automaticAudioRecording,
                onChanged: (_isVideoRecording || _isVideoBusy) ? null : (value) async {
                  await _setAutomaticAudioRecording(value);
                  setSheetState(() {});
                },
              ),
              if (_focusStatusMessage != null)
                Text(_focusStatusMessage!, style: const TextStyle(color: Color(0xFF20C6C1))),
              if (_cameraControlMessage != null) Text(_cameraControlMessage!, style: const TextStyle(color: Colors.orangeAccent)),
              const SizedBox(height: 8),
              Text('Detection: ${_detectionMessage ?? 'Initializing'}', maxLines: 2, overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _initializeApp() async {
    await _loadAudioPreference();
    if (mounted) await _initializeCamera();
  }

  Future<void> _loadAudioPreference() async {
    try {
      final directory = await getApplicationSupportDirectory();
      final file = File('${directory.path}/camera-audio-enabled.txt');
      if (!await file.exists()) return;
      final enabled = (await file.readAsString()).trim() == 'true';
      if (mounted) setState(() => _automaticAudioRecording = enabled);
    } catch (_) {
      // Keep the safe, user-visible default: automatic audio is enabled.
    }
  }

  Future<void> _setAutomaticAudioRecording(bool enabled) async {
    setState(() => _automaticAudioRecording = enabled);
    try {
      final directory = await getApplicationSupportDirectory();
      await File('${directory.path}/camera-audio-enabled.txt')
          .writeAsString(enabled ? 'true' : 'false');
    } catch (error) {
      if (mounted) {
        setState(() => _cameraControlMessage = 'ذخیره تنظیم صدای خودکار ناموفق بود: $error');
      }
    }
  }

  void _showShareOptions() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF10152B),
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('اشتراک‌گذاری ضبط', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              if (_lastVideoPath != null)
                ListTile(
                  leading: const Icon(Icons.videocam_outlined),
                  title: const Text('فقط ویدئو (بدون صدا)'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    unawaited(_shareRecording(includeVideo: true, includeAudio: false));
                  },
                ),
              if (_lastAudioPath != null)
                ListTile(
                  leading: const Icon(Icons.graphic_eq),
                  title: const Text('فقط صدا (M4A)'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    unawaited(_shareRecording(includeVideo: false, includeAudio: true));
                  },
                ),
              if (_lastVideoPath != null && _lastAudioPath != null)
                ListTile(
                  leading: const Icon(Icons.attach_file),
                  title: const Text('هر دو فایل با هم'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    unawaited(_shareRecording(includeVideo: true, includeAudio: true));
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _shareRecording({
    required bool includeVideo,
    required bool includeAudio,
  }) async {
    final files = <XFile>[];
    if (includeVideo && _lastVideoPath != null &&
        await File(_lastVideoPath!).exists()) {
      files.add(XFile(_lastVideoPath!));
    }
    if (includeAudio && _lastAudioPath != null &&
        await File(_lastAudioPath!).exists()) {
      files.add(XFile(_lastAudioPath!));
    }
    if (files.isEmpty) {
      if (mounted) setState(() => _videoMessage = 'فایل ضبط انتخاب‌شده در دسترس نیست.');
      return;
    }
    try {
      await SharePlus.instance.share(
        ShareParams(files: files, title: 'اشتراک‌گذاری ضبط Object Lock AI'),
      );
    } catch (error) {
      if (mounted) setState(() => _videoMessage = 'بازکردن پنجره اشتراک‌گذاری ناموفق بود: $error');
    }
  }

  Future<void> _disposeCameraResources(CameraController? controller) async {
    await _stopPersonDetectionStream(controller: controller);
    try {
      String? audioPath;
      DateTime? audioStoppedAt;
      if (_isRecording) {
        try {
          audioPath = await _recorder.stop() ?? _activeRecordingSession?.audioPath;
          audioStoppedAt = DateTime.now();
        } catch (_) {
          // Preserve video even if microphone finalization fails.
        }
        _isRecording = false;
      }

      if (controller?.value.isRecordingVideo ?? false) {
        final temporaryVideo = await controller!.stopVideoRecording();
        final session = _activeRecordingSession;
        if (session != null) {
          final finalized = await const RecordingSessionFinalizer().finalize(
            session: session,
            temporaryVideoPath: temporaryVideo.path,
            audioPath: audioPath,
            videoStoppedAt: DateTime.now(),
            audioStoppedAt: audioStoppedAt,
          );
          _lastVideoPath = finalized.videoPath;
          _lastAudioPath = finalized.audioPath;
          _activeRecordingSession = null;
          try {
            await File(temporaryVideo.path).delete();
          } on FileSystemException {
            // The camera plugin may already have moved or removed its cache file.
          }
        }
      }
    } catch (_) {
      // Disposal must continue even when a platform recording cannot be recovered.
    } finally {
      try {
        _recordingFrameWatchdog?.cancel();
      _recordingFrameWatchdog = null;
      await _recorder.dispose();
      } catch (_) {
        // Recorder disposal is best-effort during widget teardown.
      }
      await controller?.dispose();
      await _personDetector.dispose();
      await _faceLandmarkDetector.close();
      await _faceEmbeddingEngine.dispose();
      await _faceMaskDetectionEngine.dispose();
      await _poseDetectionEngine.close();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusIndicatorTimer?.cancel();
    _poseExpiryTimer?.cancel();
    ++_cameraGeneration;
    final controller = _cameraController;
    _cameraController = null;
    unawaited(_cameraOperations.run(() => _disposeCameraResources(controller)));
    super.dispose();
  }

  String get _cameraStatusLabel => switch (_cameraState.status) {
        CameraSessionStatus.idle => 'متوقف',
        CameraSessionStatus.initializing => 'در حال راه‌اندازی',
        CameraSessionStatus.permissionDenied => 'نیازمند مجوز',
        CameraSessionStatus.unavailable => 'در دسترس نیست',
        CameraSessionStatus.error => 'دارای خطا',
        CameraSessionStatus.ready => 'آماده',
      };

  Widget _buildCameraPreview() {
    final controller = _cameraController;
    if (_cameraState.isReady && controller != null) {
      return CameraPreview(controller);
    }

    final isInitializing =
        _cameraState.status == CameraSessionStatus.initializing;
    final title = switch (_cameraState.status) {
      CameraSessionStatus.idle => 'دوربین متوقف است',
      CameraSessionStatus.initializing => 'در حال راه‌اندازی دوربین…',
      CameraSessionStatus.permissionDenied => 'مجوز دوربین لازم است',
      CameraSessionStatus.unavailable => 'دوربین در دسترس نیست',
      CameraSessionStatus.error => 'راه‌اندازی دوربین ناموفق بود',
      CameraSessionStatus.ready => 'دوربین آماده است',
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
                      label: const Text('تلاش دوباره'),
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
                      label: const Text('راه‌اندازی دوباره دوربین'),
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
                  onTapUp: (details) {
                    unawaited(_focusCameraAt(
                      details.localPosition,
                      constraints.biggest,
                    ));
                    _selectPersonAt(
                      details.localPosition,
                      constraints.biggest,
                    );
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _buildCameraPreview(),
                      if (_focusIndicatorPosition case final focusPosition?)
                        Positioned(
                          left: focusPosition.dx - 25,
                          top: focusPosition.dy - 25,
                          child: IgnorePointer(
                            child: Container(
                              width: 50,
                              height: 50,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: const Color(0xFFE5B982),
                                  width: 2,
                                ),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x88654320),
                                    blurRadius: 10,
                                  ),
                                ],
                              ),
                              child: const Center(
                                child: Icon(
                                  Icons.center_focus_strong,
                                  size: 22,
                                  color: Color(0xFFE5B982),
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (_cameraState.isReady && _detectionImageSize != null)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: CustomPaint(
                              painter: PersonOverlayPainter(
                                people: _trackingFrameStale ? const [] : _trackedPeople,
                                imageSize: _detectionImageSize!,
                                mirror: _cameras.isNotEmpty && _cameras[_activeCameraIndex].lensDirection == CameraLensDirection.front,
                                selectedTrackIds: _trackingFrameStale ? const {} : _multiTargetSelection.selectedTrackIds,
                                selectedTrackBoxes: _trackingFrameStale ? const {} : _multiTargetSelection.boxes,
                                selectedTrackNames: {
                                   ..._recognizedTrackNames,
                                   ..._multiTargetSelection.names,
                                 },
                                 lostTrackIds: _trackingFrameStale ? const {} : _multiTargetSelection.lostTrackIds,
                                 faceLandmarks: _trackingFrameStale
                                     ? const []
                                     : _faceLandmarks,
                                 poseLandmarks: const {},
                                 poseLandmarksByTrack: _trackingFrameStale
                                     ? const {}
                                     : {
                                         for (final entry in _poseTrackStore.states.entries)
                                           entry.key: entry.value.landmarks,
                                       },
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
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _glassPanel(
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              Icon(Icons.center_focus_strong, color: Color(0xFF20C6C1), size: 19),
                              SizedBox(width: 8),
                              Text('OBJECT LOCK AI', style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 0.8)),
                            ]),
                          ),
                          radius: BorderRadius.circular(18),
                        ),
                        const SizedBox(width: 10),
                        _glassIconButton(
                          icon: Icons.cameraswitch, tooltip: 'تعویض دوربین',
                          onPressed: _cameras.length > 1 && _cameraState.isReady && !_isVideoRecording ? _switchCamera : null,
                        ),
                        const SizedBox(width: 8),
                        _glassIconButton(
                          icon: Icons.settings, tooltip: 'تنظیمات دوربین',
                          onPressed: _cameraState.isReady ? _showCameraSettings : null,
                        ),
                        const SizedBox(width: 8),
                        _glassIconButton(
                          icon: Icons.video_library_outlined,
                          tooltip: 'گالری ضبط‌ها',
                          onPressed: _openRecordingGallery,
                        ),
                        const SizedBox(width: 8),
                        _glassIconButton(
                          icon: Icons.face_6_outlined,
                          tooltip: 'مدیریت هویت‌های ثبت‌شده',
                          onPressed: _openIdentityManagement,
                        ),
                      ],
                    ),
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
                    Text(_cameraState.isReady ? 'زنده' : 'دوربین: $_cameraStatusLabel',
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
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.sizeOf(context).height * 0.62,
                      ),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(children: [
                            Expanded(child: Text(
                              _detectionMessage ?? 'راه‌اندازی تشخیص سوژه…',
                              maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11, color: Colors.white70),
                            )),
                            IconButton(
                              tooltip: _showDiagnostics ? 'پنهان‌کردن وضعیت تحلیل' : 'نمایش وضعیت تحلیل',
                              visualDensity: VisualDensity.compact,
                              onPressed: () => setState(() => _showDiagnostics = !_showDiagnostics),
                              icon: Icon(_showDiagnostics ? Icons.expand_less : Icons.tune, size: 18, color: const Color(0xFF20C6C1)),
                            ),
                            if (_multiTargetSelection.activeTrackId != null)
                              IconButton(
                                tooltip: 'نام‌گذاری سوژه',
                                visualDensity: VisualDensity.compact,
                                onPressed: _renameSelectedTarget,
                                icon: const Icon(Icons.edit, size: 18, color: Color(0xFFE5B982)),
                              ),
                            if (_isVideoRecording)
                              Text(
                                _isRecording ? '● REC • MIC' : '● REC • VIDEO',
                                style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w800),
                              ),
                          ]),
                          if (_multiTargetSelection.count > 0)
                            Padding(
                              padding: const EdgeInsets.only(top: 5, bottom: 3),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${_multiTargetSelection.count} سوژه انتخاب شده',
                                      style: const TextStyle(
                                        color: Color(0xFFE5B982),
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  TextButton.icon(
                                    onPressed: () => setState(() {
                                      _multiTargetSelection.clear();
                                      _detectionMessage = 'انتخاب همه سوژه‌ها پاک شد.';
                                    }),
                                    icon: const Icon(Icons.close, size: 16),
                                    label: const Text('پاک‌کردن انتخاب‌ها'),
                                    style: TextButton.styleFrom(
                                      foregroundColor: Colors.white70,
                                      visualDensity: VisualDensity.compact,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (_showDiagnostics) ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 3, bottom: 8),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _sportsMessage,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 10, color: Color(0xFFE5B982)),
                                  ),
                                  ..._poseTrackStore.states.entries.take(MultiTargetSelection.maximumSelectedTracks).map((entry) {
                                    final metrics = entry.value.motion;
                                    if (metrics == null) return const SizedBox.shrink();
                                    final velocity = metrics.maximumAngularVelocityDegreesPerSecond;
                                    return Text(
                                      'شخص ${entry.key} • زانو ${_formatPoseAngle(metrics.leftKneeAngleDegrees)}/${_formatPoseAngle(metrics.rightKneeAngleDegrees)} • آرنج ${_formatPoseAngle(metrics.leftElbowAngleDegrees)}/${_formatPoseAngle(metrics.rightElbowAngleDegrees)} • ${metrics.isMoving ? 'تغییر مفصل' : 'پایدار'} ${velocity?.round() ?? '—'}°/ث',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 9, color: Colors.white70),
                                    );
                                  }),
                                  if (_isVideoRecording)
                                    Text(
                                      _frameDiagnosticsMessage,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 10, color: Colors.white70),
                                    ),
                                  Text(
                                    _motionMessage,
                                    maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 10, color: Colors.white54),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(_maskMessage, maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 10, color: Colors.white54)),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                _faceLandmarkMessage,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 10, color: Colors.white54),
                              ),
                            ),
                          ),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _faceIdentityMessage,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 10, color: Colors.white70),
                                ),
                              ),
                              TextButton.icon(
                                onPressed: _latestFaceEmbeddings.length == 1
                                    ? _enrollCurrentFace
                                    : null,
                                icon: const Icon(Icons.person_add_alt_1, size: 15),
                                label: const Text('ثبت چهره', style: TextStyle(fontSize: 11)),
                              ),
                            ],
                          ),
                          ],
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              _glassIconButton(
                                icon: _flashEnabled ? Icons.flash_on : Icons.flash_off,
                                tooltip: _flashEnabled ? 'خاموش‌کردن فلاش' : 'روشن‌کردن فلاش',
                                onPressed: _cameraState.isReady ? _toggleFlash : null,
                                color: _flashEnabled ? const Color(0xFFE5B982) : null,
                              ),
                              _glassIconButton(
                                icon: Icons.zoom_out, tooltip: 'کاهش بزرگ‌نمایی',
                                onPressed: _zoomLevel > _minZoomLevel ? () => _stepZoom(-0.5) : null,
                              ),
                              _glassIconButton(
                                icon: _isVideoRecording ? Icons.stop : Icons.fiber_manual_record,
                                tooltip: _isVideoRecording ? 'توقف ضبط ویدئو' : 'شروع ضبط ویدئو',
                                onPressed: _isVideoBusy || !_cameraState.isReady ? null : (_isVideoRecording ? _stopVideoRecording : _startVideoRecording),
                                color: Colors.redAccent, prominent: true,
                              ),
                              _glassIconButton(
                                icon: Icons.zoom_in, tooltip: 'افزایش بزرگ‌نمایی',
                                onPressed: _zoomLevel < _maxZoomLevel ? () => _stepZoom(0.5) : null,
                              ),
                            ],
                          ),
                          if (_lastVideoPath != null || _lastAudioPath != null) ...[
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: _showShareOptions,
                                icon: const Icon(Icons.share_outlined, size: 18),
                                label: const Text('اشتراک‌گذاری ضبط ذخیره‌شده'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  side: BorderSide(color: Colors.white.withValues(alpha: 0.24)),
                                  visualDensity: VisualDensity.compact,
                                ),
                              ),
                            ),
                          ],
                          if (_videoMessage != null || _cameraControlMessage != null) ...[
                            const SizedBox(height: 7),
                            Text(
                              _cameraControlMessage ?? _videoMessage!,
                              maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 10, color: Colors.white70),
                            ),
                          ],
                          if (_isVideoRecording)
                            Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: Text(
                                'فریم دریافتی: $_videoFramesReceived  •  پردازش‌شده: $_videoFramesProcessed  •  خطا: $_videoFrameErrors',
                                style: const TextStyle(fontSize: 10, color: Colors.white60),
                              ),
                            ),
                          if (_lastVideoPath != null || _lastAudioPath != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                _lastVideoPath != null && _lastAudioPath != null
                                    ? 'ویدئوی بی‌صدا و فایل صوتی جداگانه ذخیره شدند'
                                    : _lastVideoPath != null
                                        ? 'ویدئوی بی‌صدا ذخیره شد'
                                        : 'فایل صوتی M4A جداگانه ذخیره شد',
                                style: const TextStyle(fontSize: 10, color: Colors.white60),
                              ),
                            ),
                          ],
                        ),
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
