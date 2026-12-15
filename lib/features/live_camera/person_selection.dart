import 'dart:ui';

import 'package:flutter_litert/flutter_litert.dart' show CoverFitTransform;

import '../../engines/tracking/multi_person_tracker.dart';

/// Returns the temporary track ID under [position] in the visible preview.
///
/// The mapping is identical to the overlay's cover-fit crop and front-camera
/// mirror transform. A small hit slop makes narrow boxes easier to tap.
int? hitTestTrackedPerson({
  required List<TrackedPerson> people,
  required Offset position,
  required Size imageSize,
  required Size viewSize,
  bool mirror = false,
  double hitSlop = 10,
}) {
  if (people.isEmpty ||
      !imageSize.width.isFinite ||
      !imageSize.height.isFinite ||
      !viewSize.width.isFinite ||
      !viewSize.height.isFinite ||
      imageSize.width <= 0 ||
      imageSize.height <= 0 ||
      viewSize.width <= 0 ||
      viewSize.height <= 0 ||
      !position.dx.isFinite ||
      !position.dy.isFinite ||
      !hitSlop.isFinite ||
      hitSlop < 0) {
    return null;
  }

  final transform = CoverFitTransform.cover(
    sourceWidth: imageSize.width,
    sourceHeight: imageSize.height,
    viewWidth: viewSize.width,
    viewHeight: viewSize.height,
    mirror: mirror,
  );

  int? selectedTrackId;
  var closestDistance = double.infinity;

  for (final person in people) {
    final box = person.detection.box;
    final topLeft = transform.map(
      box.left * imageSize.width,
      box.top * imageSize.height,
    );
    final bottomRight = transform.map(
      box.right * imageSize.width,
      box.bottom * imageSize.height,
    );
    final rect = Rect.fromPoints(topLeft, bottomRight);
    if (!rect.inflate(hitSlop).contains(position)) continue;

    final dx = rect.center.dx - position.dx;
    final dy = rect.center.dy - position.dy;
    final distance = dx * dx + dy * dy;
    if (distance < closestDistance) {
      closestDistance = distance;
      selectedTrackId = person.trackId;
    }
  }

  return selectedTrackId;
}

/// Maps a tap in the visible cover-fitted preview to normalized source-image
/// coordinates. Returns null when the geometry or tap position is invalid.
Offset? mapPreviewTapToNormalizedPoint({
  required Offset position,
  required Size imageSize,
  required Size viewSize,
  bool mirror = false,
}) {
  if (!position.dx.isFinite ||
      !position.dy.isFinite ||
      !imageSize.width.isFinite ||
      !imageSize.height.isFinite ||
      !viewSize.width.isFinite ||
      !viewSize.height.isFinite ||
      imageSize.width <= 0 ||
      imageSize.height <= 0 ||
      viewSize.width <= 0 ||
      viewSize.height <= 0 ||
      position.dx < 0 ||
      position.dy < 0 ||
      position.dx > viewSize.width ||
      position.dy > viewSize.height) {
    return null;
  }

  final widthScale = viewSize.width / imageSize.width;
  final heightScale = viewSize.height / imageSize.height;
  final scale = widthScale > heightScale ? widthScale : heightScale;
  final offsetX = (viewSize.width - imageSize.width * scale) / 2;
  final offsetY = (viewSize.height - imageSize.height * scale) / 2;

  final sourceX = (position.dx - offsetX) / scale;
  final sourceY = (position.dy - offsetY) / scale;
  var normalizedX = sourceX / imageSize.width;
  final normalizedY = sourceY / imageSize.height;
  if (mirror) normalizedX = 1 - normalizedX;

  if (normalizedX < 0 ||
      normalizedX > 1 ||
      normalizedY < 0 ||
      normalizedY > 1) {
    return null;
  }
  return Offset(normalizedX, normalizedY);
}
