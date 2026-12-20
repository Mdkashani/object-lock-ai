import '../../core/geometry/normalized_rect.dart';
import 'object_reidentification.dart';

/// One object detection emitted by any detector backend.
///
/// Coordinates are normalized to the camera frame. [confidence] is the
/// detector's confidence, not an identity confidence.
class PersonDetection {
  PersonDetection({
    required this.box,
    required this.confidence,
    this.label = 'person',
    this.appearance,
  }) {
    if (!confidence.isFinite || confidence < 0 || confidence > 1) {
      throw ArgumentError.value(confidence, 'confidence', 'Must be in [0, 1].');
    }
  }

  final NormalizedRect box;
  final double confidence;
  final String label;
  final ObjectAppearanceSignature? appearance;
}

/// An object detection associated with a short-lived camera-session track ID.
///
/// A track ID is not a verified employee identity and must not be persisted
/// as an employee ID.
class TrackedPerson {
  const TrackedPerson({
    required this.trackId,
    required this.detection,
    required this.iou,
    this.identityKey,
  });

  final int trackId;
  final PersonDetection detection;

  /// IoU with the previous observation; zero for a newly-created track.
  final double iou;
  final String? identityKey;
}

class _Track {
  _Track({
    required this.id,
    required this.box,
    required this.lastDetectionBox,
    required this.lastSeenMs,
    required this.label,
    required this.identityKey,
    this.lastAppearanceSignature,
  });

  final int id;
  NormalizedRect box;
  NormalizedRect lastDetectionBox;
  int lastSeenMs;
  final String label;
  final String identityKey;
  ObjectAppearanceSignature? lastAppearanceSignature;
  double velocityX = 0;
  double velocityY = 0;

  NormalizedRect predictBox(int timestampMs) {
    final elapsed =
        (timestampMs - lastSeenMs).clamp(0, 1000).toDouble();
    final dx = velocityX * elapsed;
    final dy = velocityY * elapsed;
    final left = (lastDetectionBox.left + dx).clamp(0.0, 1.0).toDouble();
    final top = (lastDetectionBox.top + dy).clamp(0.0, 1.0).toDouble();
    final right = (lastDetectionBox.right + dx).clamp(0.0, 1.0).toDouble();
    final bottom = (lastDetectionBox.bottom + dy).clamp(0.0, 1.0).toDouble();
    if (right <= left || bottom <= top) return lastDetectionBox;
    return NormalizedRect.fromLTRB(left, top, right, bottom);
  }
}

/// Detector-agnostic, single-camera multi-object tracker based on IoU.
///
/// This tracker uses IoU for short-term association and an appearance gallery
/// for re-identifying manually named non-face objects. A visual match is a
/// candidate, not proof of real-world identity. Track IDs remain temporary.
class MultiPersonTracker {
  MultiPersonTracker({
    this.minimumIou = 0.25,
    this.highConfidenceThreshold = 0.5,
    this.lowConfidenceThreshold = 0.1,
    this.smoothingFactor = 0.72,
    this.maxTrackAge = const Duration(seconds: 8),
  }) {
    if (!minimumIou.isFinite || minimumIou < 0 || minimumIou > 1) {
      throw ArgumentError.value(minimumIou, 'minimumIou', 'Must be in [0, 1].');
    }
    if (!highConfidenceThreshold.isFinite ||
        highConfidenceThreshold < 0 || highConfidenceThreshold > 1) {
      throw ArgumentError.value(highConfidenceThreshold, 'highConfidenceThreshold', 'Must be in [0, 1].');
    }
    if (!lowConfidenceThreshold.isFinite ||
        lowConfidenceThreshold < 0 || lowConfidenceThreshold > highConfidenceThreshold) {
      throw ArgumentError.value(lowConfidenceThreshold, 'lowConfidenceThreshold', 'Must be in [0, highConfidenceThreshold].');
    }
    if (!smoothingFactor.isFinite || smoothingFactor <= 0 || smoothingFactor > 1) {
      throw ArgumentError.value(smoothingFactor, 'smoothingFactor', 'Must be in (0, 1].');
    }
    if (maxTrackAge <= Duration.zero) {
      throw ArgumentError.value(maxTrackAge, 'maxTrackAge', 'Must be positive.');
    }
  }

  final double minimumIou;
  final double highConfidenceThreshold;
  final double lowConfidenceThreshold;
  final double smoothingFactor;
  final Duration maxTrackAge;
  final Map<int, _Track> _tracks = {};
  final ObjectReidentificationGallery _objectGallery =
      ObjectReidentificationGallery();
  int _nextTrackId = 1;
  int? _lastTimestampMs;

  int get activeTrackCount => _tracks.length;

  /// IDs retained for association, including temporarily missing subjects.
  Set<int> get activeTrackIds => Set.unmodifiable(_tracks.keys);

  /// Stores a user-assigned name and appearance sample for a non-face object.
  /// Returns the stable gallery key, or null when no usable appearance exists.
  String? rememberIdentity({
    required int trackId,
    required String displayName,
    required int timestampMs,
  }) {
    final track = _tracks[trackId];
    final signature = track?.lastAppearanceSignature;
    if (track == null ||
        track.label.toLowerCase() == 'person' ||
        signature == null) {
      return null;
    }
    _objectGallery.remember(
      identityKey: track.identityKey,
      label: track.label,
      displayName: displayName,
      signature: signature,
      timestampMs: timestampMs,
    );
    return track.identityKey;
  }

  /// Associates detections from one frame with existing tracks.
  ///
  /// Detections are considered in descending confidence order. Each existing
  /// track can be assigned at most once per frame. Unmatched detections start
  /// new tracks; unmatched tracks remain available until [maxTrackAge].
  List<TrackedPerson> update(
    List<PersonDetection> detections, {
    required int timestampMs,
    double cameraMotionDx = 0,
    double cameraMotionDy = 0,
  }) {
    if (timestampMs < 0) {
      throw ArgumentError.value(timestampMs, 'timestampMs', 'Must be non-negative.');
    }
    if (!cameraMotionDx.isFinite || !cameraMotionDy.isFinite ||
        cameraMotionDx.abs() > 1 || cameraMotionDy.abs() > 1) {
      throw ArgumentError('Camera motion offsets must be finite normalized values.');
    }
    if (_lastTimestampMs != null && timestampMs < _lastTimestampMs!) {
      throw ArgumentError('Frame timestamps must be monotonic.');
    }
    _lastTimestampMs = timestampMs;

    _tracks.removeWhere(
      (_, track) => timestampMs - track.lastSeenMs > maxTrackAge.inMilliseconds,
    );

    final indexed = detections.indexed.toList();
    final highConfidence = indexed
        .where((entry) => entry.$2.confidence >= highConfidenceThreshold)
        .toList()
      ..sort((a, b) => b.$2.confidence.compareTo(a.$2.confidence));
    final lowConfidence = indexed
        .where((entry) =>
            entry.$2.confidence >= lowConfidenceThreshold &&
            entry.$2.confidence < highConfidenceThreshold)
        .toList()
      ..sort((a, b) => b.$2.confidence.compareTo(a.$2.confidence));

    final unmatchedTrackIds = _tracks.keys.toSet();
    final output = <(int, TrackedPerson)>[];

    void associate(
      List<(int, PersonDetection)> candidates, {
      required bool createUnmatchedTracks,
    }) {
      for (final entry in candidates) {
        final originalIndex = entry.$1;
        final detection = entry.$2;
        int? bestTrackId;
        var bestIou = -1.0;

        for (final trackId in unmatchedTrackIds) {
          final track = _tracks[trackId]!;
          final predictedBox = _translateBox(
            track.predictBox(timestampMs),
            cameraMotionDx,
            cameraMotionDy,
          );
          final score = _intersectionOverUnion(detection.box, predictedBox);
          if (track.label == detection.label &&
              score > 0 && score >= minimumIou && score > bestIou) {
            bestIou = score;
            bestTrackId = trackId;
          }
        }

        if (bestTrackId == null) {
          if (!createUnmatchedTracks) continue;
          final id = _nextTrackId++;
          final category = detection.label.toLowerCase();
          final remembered = category == 'person' || detection.appearance == null
              ? null
              : _objectGallery.match(
                  label: category,
                  signature: detection.appearance!,
                  timestampMs: timestampMs,
                );
          final identityKey = remembered?.identityKey ??
              (category == 'person' ? 'person-track-$id' : 'object-track-$timestampMs-$id');
          _tracks[id] = _Track(
            id: id,
            box: detection.box,
            lastDetectionBox: detection.box,
            lastSeenMs: timestampMs,
            label: detection.label,
            identityKey: identityKey,
            lastAppearanceSignature: detection.appearance,
          );
          output.add((
            originalIndex,
            TrackedPerson(
              trackId: id,
              detection: detection,
              iou: 0,
              identityKey: identityKey,
            ),
          ));
        } else {
          unmatchedTrackIds.remove(bestTrackId);
          final track = _tracks[bestTrackId]!;
          final elapsedMs = timestampMs - track.lastSeenMs;
          if (elapsedMs > 0) {
            final observedVelocityX =
                (detection.box.centerX -
                    track.lastDetectionBox.centerX -
                    cameraMotionDx) /
                    elapsedMs;
            final observedVelocityY =
                (detection.box.centerY -
                    track.lastDetectionBox.centerY -
                    cameraMotionDy) /
                    elapsedMs;
            track
              ..velocityX = track.velocityX * 0.25 + observedVelocityX * 0.75
              ..velocityY = track.velocityY * 0.25 + observedVelocityY * 0.75;
          }
          final stableBox = _smoothBox(track.box, detection.box);
          track
            ..box = stableBox
            ..lastDetectionBox = detection.box
            ..lastSeenMs = timestampMs
            ..lastAppearanceSignature =
                detection.appearance ?? track.lastAppearanceSignature;
          if (track.label.toLowerCase() != 'person' &&
              detection.appearance != null) {
            _objectGallery.refresh(
              identityKey: track.identityKey,
              signature: detection.appearance!,
              timestampMs: timestampMs,
            );
          }
          output.add((
            originalIndex,
            TrackedPerson(
              trackId: bestTrackId,
              detection: PersonDetection(
                box: stableBox,
                confidence: detection.confidence,
                label: detection.label,
                appearance: detection.appearance,
              ),
              iou: bestIou,
              identityKey: track.identityKey,
            ),
          ));
        }
      }
    }

    // ByteTrack-inspired two-stage association: high-confidence detections
    // establish/update tracks first; low-confidence detections can recover
    // unmatched tracks but can never create new tracks.
    associate(highConfidence, createUnmatchedTracks: true);
    associate(lowConfidence, createUnmatchedTracks: false);

    output.sort((a, b) => a.$1.compareTo(b.$1));
    return output.map((entry) => entry.$2).toList(growable: false);
  }

  NormalizedRect _translateBox(
    NormalizedRect box,
    double dx,
    double dy,
  ) {
    if (dx == 0 && dy == 0) return box;
    final left = (box.left + dx).clamp(0.0, 1.0).toDouble();
    final top = (box.top + dy).clamp(0.0, 1.0).toDouble();
    final right = (box.right + dx).clamp(0.0, 1.0).toDouble();
    final bottom = (box.bottom + dy).clamp(0.0, 1.0).toDouble();
    if (right <= left || bottom <= top) return box;
    return NormalizedRect.fromLTRB(left, top, right, bottom);
  }

  NormalizedRect _smoothBox(NormalizedRect previous, NormalizedRect next) {
    final alpha = smoothingFactor;
    return NormalizedRect.fromLTRB(
      previous.left + (next.left - previous.left) * alpha,
      previous.top + (next.top - previous.top) * alpha,
      previous.right + (next.right - previous.right) * alpha,
      previous.bottom + (next.bottom - previous.bottom) * alpha,
    );
  }

  void reset() {
    _tracks.clear();
    _lastTimestampMs = null;
    _nextTrackId = 1;
  }

  double _intersectionOverUnion(NormalizedRect a, NormalizedRect b) {
    final left = a.left > b.left ? a.left : b.left;
    final top = a.top > b.top ? a.top : b.top;
    final right = a.right < b.right ? a.right : b.right;
    final bottom = a.bottom < b.bottom ? a.bottom : b.bottom;
    if (right <= left || bottom <= top) return 0;

    final intersection = (right - left) * (bottom - top);
    final union = a.width * a.height + b.width * b.height - intersection;
    if (union <= 0) return 0;
    return intersection / union;
  }
}
