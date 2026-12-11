/// Axis-aligned rectangle whose coordinates are normalized to [0, 1].
class NormalizedRect {
  NormalizedRect._(this.left, this.top, this.right, this.bottom);

  factory NormalizedRect.fromLTRB(
    double left,
    double top,
    double right,
    double bottom,
  ) {
    if (!left.isFinite ||
        !top.isFinite ||
        !right.isFinite ||
        !bottom.isFinite) {
      throw ArgumentError('Rectangle coordinates must be finite.');
    }

    final l = left.clamp(0.0, 1.0).toDouble();
    final t = top.clamp(0.0, 1.0).toDouble();
    final r = right.clamp(0.0, 1.0).toDouble();
    final b = bottom.clamp(0.0, 1.0).toDouble();
    if (r <= l || b <= t) {
      throw ArgumentError('Rectangle must have positive area after clipping.');
    }
    return NormalizedRect._(l, t, r, b);
  }

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => right - left;
  double get height => bottom - top;
  double get centerX => (left + right) / 2;
  double get centerY => (top + bottom) / 2;
}
