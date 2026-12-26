import 'dart:typed_data';

/// A tightly packed NV21 crop and its location in the original frame.
class Nv21Region {
  const Nv21Region({
    required this.bytes,
    required this.width,
    required this.height,
    required this.left,
    required this.top,
    required this.frameWidth,
    required this.frameHeight,
  });

  final Uint8List bytes;
  final int width;
  final int height;
  final int left;
  final int top;
  final int frameWidth;
  final int frameHeight;

  /// Maps crop-local pixel coordinates to normalized full-frame coordinates.
  double fullFrameX(double cropX) => (left + cropX) / frameWidth;
  double fullFrameY(double cropY) => (top + cropY) / frameHeight;
}

/// Crops packed Android NV21 data using an even-aligned normalized ROI.
///
/// NV21 layout is Y (width*height) followed by interleaved VU chroma. Even
/// alignment is required so the chroma plane can be cropped without resampling.
class Nv21RegionCropper {
  const Nv21RegionCropper._();

  static Nv21Region? crop({
    required Uint8List bytes,
    required int frameWidth,
    required int frameHeight,
    required double left,
    required double top,
    required double right,
    required double bottom,
    double paddingFraction = 0.08,
  }) {
    if (frameWidth <= 0 ||
        frameHeight <= 0 ||
        frameWidth.isOdd ||
        frameHeight.isOdd ||
        !left.isFinite ||
        !top.isFinite ||
        !right.isFinite ||
        !bottom.isFinite ||
        !paddingFraction.isFinite ||
        paddingFraction < 0 ||
        paddingFraction > 0.5 ||
        left < 0 ||
        top < 0 ||
        right > 1 ||
        bottom > 1 ||
        right <= left ||
        bottom <= top ||
        bytes.length != frameWidth * frameHeight * 3 ~/ 2) {
      return null;
    }

    final boxWidth = right - left;
    final boxHeight = bottom - top;
    final paddedLeft = (left - boxWidth * paddingFraction).clamp(0.0, 1.0);
    final paddedTop = (top - boxHeight * paddingFraction).clamp(0.0, 1.0);
    final paddedRight = (right + boxWidth * paddingFraction).clamp(0.0, 1.0);
    final paddedBottom = (bottom + boxHeight * paddingFraction).clamp(0.0, 1.0);

    var x0 = ((paddedLeft * frameWidth).floor() ~/ 2) * 2;
    var y0 = ((paddedTop * frameHeight).floor() ~/ 2) * 2;
    var x1 = (((paddedRight * frameWidth).ceil() + 1) ~/ 2) * 2;
    var y1 = (((paddedBottom * frameHeight).ceil() + 1) ~/ 2) * 2;
    x0 = x0.clamp(0, frameWidth - 2).toInt();
    y0 = y0.clamp(0, frameHeight - 2).toInt();
    x1 = x1.clamp(x0 + 2, frameWidth).toInt();
    y1 = y1.clamp(y0 + 2, frameHeight).toInt();
    final cropWidth = x1 - x0;
    final cropHeight = y1 - y0;
    if (cropWidth < 2 || cropHeight < 2) return null;

    final ySize = frameWidth * frameHeight;
    final output = Uint8List(cropWidth * cropHeight * 3 ~/ 2);
    for (var row = 0; row < cropHeight; row++) {
      final sourceStart = (y0 + row) * frameWidth + x0;
      output.setRange(
        row * cropWidth,
        (row + 1) * cropWidth,
        bytes,
        sourceStart,
      );
    }

    final sourceChromaWidth = frameWidth;
    final cropChromaStart = ySize + (y0 ~/ 2) * sourceChromaWidth + x0;
    final outputChromaStart = cropWidth * cropHeight;
    for (var row = 0; row < cropHeight ~/ 2; row++) {
      final sourceStart = cropChromaStart + row * sourceChromaWidth;
      final outputStart = outputChromaStart + row * cropWidth;
      output.setRange(
        outputStart,
        outputStart + cropWidth,
        bytes,
        sourceStart,
      );
    }

    return Nv21Region(
      bytes: output,
      width: cropWidth,
      height: cropHeight,
      left: x0,
      top: y0,
      frameWidth: frameWidth,
      frameHeight: frameHeight,
    );
  }
}
