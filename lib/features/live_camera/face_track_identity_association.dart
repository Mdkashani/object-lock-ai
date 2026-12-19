import 'dart:ui';

import '../../engines/tracking/multi_person_tracker.dart';

/// Associates a detected face with the most specific body/object detection
/// that contains its center. Coordinates are expressed in the same
/// rotation-corrected, downscaled image space.
int? associateFaceToTrack({
  required Rect faceBounds,
  required Size imageSize,
  required List<TrackedPerson> tracks,
}) {
  if (!faceBounds.left.isFinite ||
      !faceBounds.top.isFinite ||
      !faceBounds.right.isFinite ||
      !faceBounds.bottom.isFinite ||
      faceBounds.width <= 0 ||
      faceBounds.height <= 0 ||
      !imageSize.width.isFinite ||
      !imageSize.height.isFinite ||
      imageSize.width <= 0 ||
      imageSize.height <= 0) {
    return null;
  }

  final centerX = faceBounds.center.dx / imageSize.width;
  final centerY = faceBounds.center.dy / imageSize.height;
  if (centerX < 0 || centerX > 1 || centerY < 0 || centerY > 1) {
    return null;
  }

  TrackedPerson? best;
  var smallestArea = double.infinity;
  for (final track in tracks) {
    final box = track.detection.box;
    if (centerX < box.left ||
        centerX > box.right ||
        centerY < box.top ||
        centerY > box.bottom) {
      continue;
    }
    final area = box.width * box.height;
    if (area < smallestArea) {
      smallestArea = area;
      best = track;
    }
  }
  return best?.trackId;
}

/// A possible mapping from one live track to one consent-enrolled identity.
/// Similarity is a model score, not a calibrated probability.
class FaceTrackIdentityCandidate {
  const FaceTrackIdentityCandidate({
    required this.trackId,
    required this.identityId,
    required this.displayName,
    required this.similarity,
  });

  final int trackId;
  final String identityId;
  final String displayName;
  final double similarity;
}

/// Resolves face matches conservatively:
/// - each track receives at most one identity;
/// - close competing identities are rejected;
/// - one enrolled identity cannot be assigned to two simultaneous tracks.
///
/// A single remaining candidate is not independently proof of identity. The
/// caller must label the result as a possible match until human confirmation.
Map<int, FaceTrackIdentityCandidate> resolveUniqueFaceTrackIdentities(
  List<FaceTrackIdentityCandidate> candidates, {
  double minimumAmbiguityMargin = 0.05,
}) {
  if (!minimumAmbiguityMargin.isFinite || minimumAmbiguityMargin < 0) {
    throw ArgumentError.value(minimumAmbiguityMargin, 'minimumAmbiguityMargin');
  }

  final byTrack = <int, List<FaceTrackIdentityCandidate>>{};
  for (final candidate in candidates) {
    if (candidate.trackId <= 0 ||
        candidate.identityId.trim().isEmpty ||
        candidate.displayName.trim().isEmpty ||
        !candidate.similarity.isFinite ||
        candidate.similarity < 0 ||
        candidate.similarity > 1) {
      continue;
    }
    byTrack.putIfAbsent(candidate.trackId, () => []).add(candidate);
  }

  final bestByTrack = <int, FaceTrackIdentityCandidate>{};
  for (final entry in byTrack.entries) {
    final ranked = entry.value.toList()
      ..sort((a, b) => b.similarity.compareTo(a.similarity));
    if (ranked.length > 1 &&
        ranked.first.similarity - ranked[1].similarity <
            minimumAmbiguityMargin) {
      continue;
    }
    bestByTrack[entry.key] = ranked.first;
  }

  final byIdentity = <String, List<FaceTrackIdentityCandidate>>{};
  for (final candidate in bestByTrack.values) {
    byIdentity.putIfAbsent(candidate.identityId, () => []).add(candidate);
  }

  final resolved = <int, FaceTrackIdentityCandidate>{};
  for (final entry in byIdentity.entries) {
    final ranked = entry.value.toList()
      ..sort((a, b) => b.similarity.compareTo(a.similarity));
    if (ranked.length > 1 &&
        ranked.first.similarity - ranked[1].similarity <
            minimumAmbiguityMargin) {
      continue;
    }
    resolved[ranked.first.trackId] = ranked.first;
  }
  return Map.unmodifiable(resolved);
}
