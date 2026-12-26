import 'package:flutter/foundation.dart' show mapEquals, setEquals;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_litert/flutter_litert.dart';

import '../../core/geometry/normalized_rect.dart';
import '../../engines/detection/face_landmark_detector.dart';
import '../../engines/tracking/multi_person_tracker.dart';
import '../../engines/motion/exercise_motion_analyzer.dart';

/// Paints normalized tracked-person boxes over the camera's cover-fitted view.
class PersonOverlayPainter extends CustomPainter {
  const PersonOverlayPainter({
    required this.people,
    required this.imageSize,
    this.mirror = false,
    this.selectedTrackId,
    this.selectedTrackIds = const {},
    this.selectedTrackBoxes = const {},
    this.selectedTrackNames = const {},
    this.lostTrackIds = const {},
    this.selectedTargetBox,
    this.targetTrackingLost = false,
    this.selectedTargetName,
    this.faceLandmarks = const [],
    this.poseLandmarks = const {},
    this.poseLandmarksByTrack = const {},
  });

  final List<TrackedPerson> people;
  final Size imageSize;
  final bool mirror;
  final int? selectedTrackId;
  final Set<int> selectedTrackIds;
  final Map<int, NormalizedRect> selectedTrackBoxes;
  final Map<int, String> selectedTrackNames;
  final Set<int> lostTrackIds;
  final NormalizedRect? selectedTargetBox;
  final bool targetTrackingLost;
  final String? selectedTargetName;
  final List<FaceLandmarkObservation> faceLandmarks;
  final Map<PoseJoint, PoseLandmark> poseLandmarks;
  final Map<int, Map<PoseJoint, PoseLandmark>> poseLandmarksByTrack;

  @override
  void paint(Canvas canvas, Size size) {
    if ((people.isEmpty &&
            selectedTargetBox == null &&
            lostTrackIds.isEmpty &&
            faceLandmarks.isEmpty &&
            poseLandmarks.isEmpty &&
            poseLandmarksByTrack.isEmpty) ||
        imageSize.width <= 0 ||
        imageSize.height <= 0) {
      return;
    }

    final transform = CoverFitTransform.cover(
      sourceWidth: imageSize.width,
      sourceHeight: imageSize.height,
      viewWidth: size.width,
      viewHeight: size.height,
      mirror: mirror,
    );
    final boxPaint = Paint()..style = PaintingStyle.stroke;
    final labelBackground = Paint()
      ..color = const Color(0xDD090B20)
      ..style = PaintingStyle.fill;

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (final person in people) {
      if (person.trackId == selectedTrackId && selectedTargetBox != null) {
        continue;
      }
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
      final isSelected = person.trackId == selectedTrackId ||
          selectedTrackIds.contains(person.trackId);
      boxPaint
        ..color = isSelected
            ? const Color(0xFFE5B982)
            : const Color(0xFF20C6C1)
        ..strokeWidth = isSelected ? 4 : 2.5;
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(8)),
        boxPaint,
      );

      final customName = selectedTrackNames[person.trackId];
      final displayName = customName == null || customName.isEmpty
          ? person.detection.label.toUpperCase()
          : customName;
      final label = TextPainter(
        text: TextSpan(
          text: '${isSelected ? 'SELECTED • ' : ''}$displayName • ID ${person.trackId}  ${(person.detection.confidence * 100).round()}%',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final labelRect = Rect.fromLTWH(
        rect.left,
        (rect.top - label.height - 8).clamp(0.0, size.height).toDouble(),
        label.width + 12,
        label.height + 8,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(labelRect, const Radius.circular(5)),
        labelBackground,
      );
      label.paint(canvas, labelRect.topLeft + const Offset(6, 4));
    }
    // Keep a visible LOST marker at each selected subject's last known box.
    for (final trackId in lostTrackIds) {
      final lostBox = selectedTrackBoxes[trackId];
      if (lostBox == null) continue;
      final topLeft = transform.map(
        lostBox.left * imageSize.width,
        lostBox.top * imageSize.height,
      );
      final bottomRight = transform.map(
        lostBox.right * imageSize.width,
        lostBox.bottom * imageSize.height,
      );
      final rect = Rect.fromPoints(topLeft, bottomRight);
      final lostPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = const Color(0xFFFF8A65);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(9)),
        lostPaint,
      );
      final customName = selectedTrackNames[trackId];
      final displayName = customName == null || customName.isEmpty
          ? 'سوژه'
          : customName;
      final label = TextPainter(
        text: TextSpan(
          text: '$displayName • گم‌شده • ID $trackId',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.rtl,
      )..layout();
      final labelRect = Rect.fromLTWH(
        rect.left,
        (rect.top - label.height - 8).clamp(0.0, size.height).toDouble(),
        label.width + 12,
        label.height + 8,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(labelRect, const Radius.circular(5)),
        labelBackground,
      );
      label.paint(canvas, labelRect.topLeft + const Offset(6, 4));
    }

    final targetBox = selectedTargetBox;
    if (targetBox != null) {
      final topLeft = transform.map(
        targetBox.left * imageSize.width,
        targetBox.top * imageSize.height,
      );
      final bottomRight = transform.map(
        targetBox.right * imageSize.width,
        targetBox.bottom * imageSize.height,
      );
      final rect = Rect.fromPoints(topLeft, bottomRight);
      final targetPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = targetTrackingLost
            ? const Color(0xFFFF8A65)
            : const Color(0xFFE5B982);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(10)),
        targetPaint,
      );
      final label = TextPainter(
        text: TextSpan(
          text: targetTrackingLost
              ? 'TARGET LOST • ${selectedTargetName ?? 'TARGET'}'
              : 'LOCKED • ${selectedTargetName ?? 'TARGET'}',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final labelRect = Rect.fromLTWH(
        rect.left,
        (rect.top - label.height - 8).clamp(0.0, size.height).toDouble(),
        label.width + 12,
        label.height + 8,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(labelRect, const Radius.circular(5)),
        labelBackground,
      );
      label.paint(canvas, labelRect.topLeft + const Offset(6, 4));
    }
    final landmarkPaint = Paint()
      ..color = const Color(0xFFFFD166)
      ..style = PaintingStyle.fill;
    final landmarkLinePaint = Paint()
      ..color = const Color(0xCC20C6C1)
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke;
    for (final face in faceLandmarks) {
      final pointsByName = <String, Offset>{};
      for (final point in face.points) {
        final position = transform.map(
          point.position.dx * imageSize.width,
          point.position.dy * imageSize.height,
        );
        pointsByName[point.name] = position;
        canvas.drawCircle(position, 3.2, landmarkPaint);
      }
      final leftEye = pointsByName['left eye'];
      final rightEye = pointsByName['right eye'];
      final nose = pointsByName['nose'];
      final mouth = pointsByName['mouth'];
      if (leftEye != null && rightEye != null) {
        canvas.drawLine(leftEye, rightEye, landmarkLinePaint);
      }
      if (nose != null && mouth != null) {
        canvas.drawLine(nose, mouth, landmarkLinePaint);
      }
    }
    final poseSets = poseLandmarksByTrack.isNotEmpty
        ? poseLandmarksByTrack.values
        : poseLandmarks.isNotEmpty
            ? <Map<PoseJoint, PoseLandmark>>[poseLandmarks]
            : const <Map<PoseJoint, PoseLandmark>>[];
    const bilateralConnections = [
      // Face outline and central features.
      (PoseJoint.nose, PoseJoint.leftEyeInner),
      (PoseJoint.leftEyeInner, PoseJoint.leftEye),
      (PoseJoint.leftEye, PoseJoint.leftEyeOuter),
      (PoseJoint.leftEyeOuter, PoseJoint.leftEar),
      (PoseJoint.nose, PoseJoint.rightEyeInner),
      (PoseJoint.rightEyeInner, PoseJoint.rightEye),
      (PoseJoint.rightEye, PoseJoint.rightEyeOuter),
      (PoseJoint.rightEyeOuter, PoseJoint.rightEar),
      (PoseJoint.nose, PoseJoint.leftMouth),
      (PoseJoint.nose, PoseJoint.rightMouth),
      (PoseJoint.leftMouth, PoseJoint.rightMouth),
      // Shoulder girdle, torso and arms.
      (PoseJoint.leftShoulder, PoseJoint.rightShoulder),
      (PoseJoint.leftShoulder, PoseJoint.leftElbow),
      (PoseJoint.leftElbow, PoseJoint.leftWrist),
      (PoseJoint.leftWrist, PoseJoint.leftPinky),
      (PoseJoint.leftWrist, PoseJoint.leftIndex),
      (PoseJoint.leftWrist, PoseJoint.leftThumb),
      (PoseJoint.rightShoulder, PoseJoint.rightElbow),
      (PoseJoint.rightElbow, PoseJoint.rightWrist),
      (PoseJoint.rightWrist, PoseJoint.rightPinky),
      (PoseJoint.rightWrist, PoseJoint.rightIndex),
      (PoseJoint.rightWrist, PoseJoint.rightThumb),
      (PoseJoint.leftShoulder, PoseJoint.leftHip),
      (PoseJoint.rightShoulder, PoseJoint.rightHip),
      (PoseJoint.leftHip, PoseJoint.rightHip),
      // Legs, heels and foot indices.
      (PoseJoint.leftHip, PoseJoint.leftKnee),
      (PoseJoint.leftKnee, PoseJoint.leftAnkle),
      (PoseJoint.leftAnkle, PoseJoint.leftHeel),
      (PoseJoint.leftHeel, PoseJoint.leftFootIndex),
      (PoseJoint.rightHip, PoseJoint.rightKnee),
      (PoseJoint.rightKnee, PoseJoint.rightAnkle),
      (PoseJoint.rightAnkle, PoseJoint.rightHeel),
      (PoseJoint.rightHeel, PoseJoint.rightFootIndex),
    ];
    const legacyConnections = [
      (PoseJoint.shoulder, PoseJoint.elbow),
      (PoseJoint.elbow, PoseJoint.wrist),
      (PoseJoint.shoulder, PoseJoint.hip),
      (PoseJoint.hip, PoseJoint.knee),
      (PoseJoint.knee, PoseJoint.ankle),
    ];
    const legacyAliases = {
      PoseJoint.shoulder,
      PoseJoint.elbow,
      PoseJoint.wrist,
      PoseJoint.hip,
      PoseJoint.knee,
      PoseJoint.ankle,
    };
    for (final landmarks in poseSets) {
      final hasBilateral = landmarks.keys.any(
        (joint) => joint == PoseJoint.leftShoulder ||
            joint == PoseJoint.rightShoulder ||
            joint == PoseJoint.leftHip ||
            joint == PoseJoint.rightHip,
      );
      final connections = hasBilateral
          ? bilateralConnections
          : legacyConnections;
      final posePoints = <PoseJoint, Offset>{};
      for (final entry in landmarks.entries) {
        if (hasBilateral && legacyAliases.contains(entry.key)) continue;
        final point = entry.value;
        final position = transform.map(
          point.x * imageSize.width,
          point.y * imageSize.height,
        );
        posePoints[entry.key] = position;
      }
      for (final connection in connections) {
        final start = posePoints[connection.$1];
        final end = posePoints[connection.$2];
        if (start != null && end != null) {
          canvas.drawLine(start, end, landmarkLinePaint);
        }
      }
      for (final position in posePoints.values) {
        canvas.drawCircle(position, 4.2, landmarkPaint);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PersonOverlayPainter oldDelegate) =>
      oldDelegate.people != people ||
      oldDelegate.imageSize != imageSize ||
      oldDelegate.mirror != mirror ||
      oldDelegate.selectedTrackId != selectedTrackId ||
      !setEquals(oldDelegate.selectedTrackIds, selectedTrackIds) ||
      !mapEquals(oldDelegate.selectedTrackBoxes, selectedTrackBoxes) ||
      !mapEquals(oldDelegate.selectedTrackNames, selectedTrackNames) ||
      !setEquals(oldDelegate.lostTrackIds, lostTrackIds) ||
      oldDelegate.selectedTargetBox != selectedTargetBox ||
      oldDelegate.targetTrackingLost != targetTrackingLost ||
      oldDelegate.selectedTargetName != selectedTargetName ||
      oldDelegate.faceLandmarks != faceLandmarks ||
      !mapEquals(oldDelegate.poseLandmarks, poseLandmarks) ||
      !mapEquals(oldDelegate.poseLandmarksByTrack, poseLandmarksByTrack);
}
