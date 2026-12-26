import 'dart:ui';

import 'package:flutter_litert/flutter_litert.dart' show CoverFitTransform;

import '../../core/geometry/normalized_rect.dart';
import '../../engines/tracking/multi_person_tracker.dart';

/// Returns whether a COCO detection belongs to a supported vehicle class.
bool isVehicleObjectCategory(String category) {
  const vehicleCategories = {'car', 'truck', 'bus', 'motorcycle'};
  return vehicleCategories.contains(category.trim().toLowerCase());
}

/// Builds a small normalized ROI around a tap on a detected vehicle.
///
/// The ROI is square in pixel space, with a side equal to 8% of the shorter
/// image dimension. It is clipped to image bounds; invalid geometry returns null.
NormalizedRect? createVehicleTapRegion({
  required Offset normalizedTap,
  required Size imageSize,
}) {
  final x = normalizedTap.dx;
  final y = normalizedTap.dy;
  if (!x.isFinite ||
      !y.isFinite ||
      x < 0 ||
      x > 1 ||
      y < 0 ||
      y > 1 ||
      !imageSize.width.isFinite ||
      !imageSize.height.isFinite ||
      imageSize.width <= 0 ||
      imageSize.height <= 0) {
    return null;
  }

  final shorterSide = imageSize.width < imageSize.height
      ? imageSize.width
      : imageSize.height;
  final sidePixels = shorterSide * 0.08;
  final halfWidth = sidePixels / imageSize.width / 2;
  final halfHeight = sidePixels / imageSize.height / 2;
  final left = (x - halfWidth).clamp(0.0, 1.0).toDouble();
  final top = (y - halfHeight).clamp(0.0, 1.0).toDouble();
  final right = (x + halfWidth).clamp(0.0, 1.0).toDouble();
  final bottom = (y + halfHeight).clamp(0.0, 1.0).toDouble();
  if (right <= left || bottom <= top) return null;
  return NormalizedRect.fromLTRB(left, top, right, bottom);
}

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

/// Holds the selected track identity separately from its last painted box.
///
/// A selected detection track can only be updated by the same track ID. If it
/// disappears, the last box is retained as a LOST marker; another nearby
/// detection is never silently adopted as the selected target.
class SelectedTargetLock {
  int? _trackId;
  NormalizedRect? _box;
  bool _isLost = false;

  int? get trackId => _trackId;
  NormalizedRect? get box => _box;
  bool get isLost => _isLost;
  bool get isLocked => _box != null && !_isLost;

  void select({
    required int? trackId,
    required NormalizedRect? box,
  }) {
    _trackId = trackId;
    _box = box;
    _isLost = box == null;
  }

  void updateFromTracks(List<TrackedPerson> people) {
    final selectedId = _trackId;
    if (selectedId == null) return;

    for (final person in people) {
      if (person.trackId == selectedId) {
        _box = person.detection.box;
        _isLost = false;
        return;
      }
    }
    _isLost = true;
  }

  /// Updates a manually selected image region (without a detector track ID).
  /// Visual fallback is deliberately disabled for track-ID-backed locks.
  void updateFromVisualTracking(NormalizedRect? box) {
    if (_trackId != null) return;
    if (box == null) {
      _isLost = true;
      return;
    }
    _box = box;
    _isLost = false;
  }

  void clear() {
    _trackId = null;
    _box = null;
    _isLost = false;
  }
}


/// Maintains independent selections for multiple detector-tracked subjects.
///
/// Selection is keyed by track ID, never by proximity. A temporarily missing
/// subject keeps its last known box and a LOST marker until the same ID returns
/// or the user explicitly removes it.
class MultiTargetSelection {
  static const int maximumSelectedTracks = 6;

  final Map<int, NormalizedRect> _boxes = {};
  final Set<int> _lostTrackIds = {};
  final Map<int, String> _names = {};
  int? _activeTrackId;

  Set<int> get selectedTrackIds => Set.unmodifiable(_boxes.keys);
  Map<int, NormalizedRect> get boxes => Map.unmodifiable(_boxes);
  Set<int> get lostTrackIds => Set.unmodifiable(_lostTrackIds);
  Map<int, String> get names => Map.unmodifiable(_names);
  int? get activeTrackId => _activeTrackId;
  int get count => _boxes.length;
  bool get canAddMore => _boxes.length < maximumSelectedTracks;

  String? nameFor(int trackId) => _names[trackId];

  /// Adds [person], or removes it when it is already selected.
  /// Returns true when the subject is selected after this operation.
  bool toggle(TrackedPerson person) {
    final id = person.trackId;
    if (_boxes.containsKey(id)) {
      remove(id);
      return false;
    }
    if (!canAddMore) return false;
    _boxes[id] = person.detection.box;
    _lostTrackIds.remove(id);
    _activeTrackId = id;
    return true;
  }

  /// Stores a display name only while the corresponding track is selected.
  bool setName(int trackId, String name) {
    if (!_boxes.containsKey(trackId)) return false;
    final normalized = name.trim();
    if (normalized.isEmpty) {
      _names.remove(trackId);
    } else {
      _names[trackId] = normalized;
    }
    _activeTrackId = trackId;
    return true;
  }

  /// Clears only the active editing target, preserving all selected tracks.
  void clearActiveSelection() {
    _activeTrackId = null;
  }

  /// Updates each selected subject only from its own track ID.
  void updateFromTracks(List<TrackedPerson> people) {
    final currentById = <int, TrackedPerson>{
      for (final person in people) person.trackId: person,
    };
    for (final id in _boxes.keys.toList(growable: false)) {
      final current = currentById[id];
      if (current == null) {
        _lostTrackIds.add(id);
      } else {
        _boxes[id] = current.detection.box;
        _lostTrackIds.remove(id);
      }
    }
  }

  /// Rebinds a previously selected LOST track to a newly-created detector
  /// track only after an external persistent-identity match has confirmed it.
  /// The prior user-assigned name and selection are preserved.
  bool rebindLostTrack({
    required int previousTrackId,
    required int nextTrackId,
    required NormalizedRect nextBox,
  }) {
    if (previousTrackId == nextTrackId ||
        !_lostTrackIds.contains(previousTrackId) ||
        !_boxes.containsKey(previousTrackId) ||
        _boxes.containsKey(nextTrackId)) {
      return false;
    }
    final name = _names.remove(previousTrackId);
    _boxes.remove(previousTrackId);
    _lostTrackIds.remove(previousTrackId);
    _boxes[nextTrackId] = nextBox;
    if (name != null) _names[nextTrackId] = name;
    if (_activeTrackId == previousTrackId) _activeTrackId = nextTrackId;
    return true;
  }

  bool remove(int trackId) {
    _lostTrackIds.remove(trackId);
    _names.remove(trackId);
    final removed = _boxes.remove(trackId) != null;
    if (_activeTrackId == trackId) {
      _activeTrackId = _boxes.isEmpty ? null : _boxes.keys.last;
    }
    return removed;
  }

  void clear() {
    _boxes.clear();
    _lostTrackIds.clear();
    _names.clear();
    _activeTrackId = null;
  }
}
