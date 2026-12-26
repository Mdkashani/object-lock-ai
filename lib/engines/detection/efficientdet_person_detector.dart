import 'package:camera/camera.dart';
import 'package:object_detection/object_detection.dart';

import '../../core/async_resource.dart';
import '../../core/geometry/normalized_rect.dart';
import '../../engines/tracking/multi_person_tracker.dart';

/// Project-owned boundary around the EfficientDet-Lite0 implementation.
///
/// COCO object detections cross this boundary; the tracker and UI remain
/// independent of the third-party detector's concrete result types.
class EfficientDetPersonDetector {
  late final AsyncResource<ObjectDetector> _resource =
      AsyncResource<ObjectDetector>(
    create: () => ObjectDetector.create(
      model: ObjectDetectionModel.efficientDetLite0,
      useCompiledModel: false,
    ),
    dispose: (detector) => detector.dispose(),
  );

  bool get isReady => _resource.value?.isReady ?? false;

  Future<void> initialize() async {
    await _resource.acquire();
  }

  Future<List<PersonDetection>> detect(
    CameraImage image, {
    CameraFrameRotation? rotation,
  }) async {
    final detector = _resource.value;
    if (detector == null || !detector.isReady) {
      throw StateError('Object detector is not initialized.');
    }

    final objects = await detector.detectFromCameraImage(
      image,
      rotation: rotation,
      maxDim: 640,
      options: const ObjectDetectorOptions(
        scoreThreshold: 0.1,
        maxResults: 30,
      ),
    );

    final detections = <PersonDetection>[];
    for (final object in objects) {
      final size = object.originalSize;
      if (!size.width.isFinite ||
          !size.height.isFinite ||
          size.width <= 0 ||
          size.height <= 0) {
        continue;
      }
      final box = object.boundingBox;
      try {
        detections.add(PersonDetection(
          box: NormalizedRect.fromLTRB(
            box.topLeft.x / size.width,
            box.topLeft.y / size.height,
            box.bottomRight.x / size.width,
            box.bottomRight.y / size.height,
          ),
          confidence: object.score,
          label: object.categoryName,
        ));
      } on ArgumentError {
        // Ignore one malformed detector result without dropping the frame.
      }
    }
    detections.sort((a, b) => b.confidence.compareTo(a.confidence));

    // The detector performs NMS in its inference isolate already. A second
    // app-side NMS can suppress two genuinely overlapping people, so preserve
    // the detector's accepted results unchanged.
    return detections;
  }

  Future<void> dispose() => _resource.dispose();
}
