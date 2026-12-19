import 'dart:ui';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/engines/detection/face_landmark_detector.dart';
import 'package:object_lock_ai/features/live_camera/person_overlay_painter.dart';

void main() {
  test('paints facial landmarks even when no object detections exist', () async {
    const face = FaceLandmarkObservation(
      normalizedBounds: Rect.fromLTWH(0.1, 0.1, 0.8, 0.8),
      points: [
        FaceLandmarkPoint(
          name: 'nose',
          position: Offset(0.5, 0.5),
        ),
      ],
      trackingId: null,
    );
    const painter = PersonOverlayPainter(
      people: [],
      imageSize: Size(100, 100),
      faceLandmarks: [face],
    );

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    painter.paint(canvas, const Size(100, 100));
    final picture = recorder.endRecording();
    final image = await picture.toImage(100, 100);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);

    expect(bytes, isNotNull);
    final centerPixelAlpha = bytes!.getUint8((50 * 100 + 50) * 4 + 3);
    expect(centerPixelAlpha, greaterThan(0));
  });
}
