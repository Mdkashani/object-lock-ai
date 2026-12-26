import 'dart:typed_data';

/// A tightly packed NV21 frame in upright image coordinates.
class UprightNv21Frame {
  const UprightNv21Frame({
    required this.bytes,
    required this.width,
    required this.height,
  });

  final Uint8List bytes;
  final int width;
  final int height;
}

/// Rotates packed NV21 frames while preserving VU chroma pairs.
class Nv21FrameRotator {
  const Nv21FrameRotator._();

  static UprightNv21Frame? rotate({
    required Uint8List bytes,
    required int width,
    required int height,
    required int rotationDegrees,
  }) {
    if (width <= 0 ||
        height <= 0 ||
        width.isOdd ||
        height.isOdd ||
        bytes.length != width * height * 3 ~/ 2 ||
        !const {0, 90, 180, 270}.contains(rotationDegrees)) {
      return null;
    }

    if (rotationDegrees == 0) {
      return UprightNv21Frame(bytes: bytes, width: width, height: height);
    }

    final swapsDimensions = rotationDegrees == 90 || rotationDegrees == 270;
    final outputWidth = swapsDimensions ? height : width;
    final outputHeight = swapsDimensions ? width : height;
    final output = Uint8List(bytes.length);
    final sourceLumaSize = width * height;
    final outputLumaSize = outputWidth * outputHeight;

    (int, int) destination(
      int x,
      int y,
      int sourceWidth,
      int sourceHeight,
    ) =>
        switch (rotationDegrees) {
          90 => (sourceHeight - 1 - y, x),
          180 => (sourceWidth - 1 - x, sourceHeight - 1 - y),
          270 => (y, sourceWidth - 1 - x),
          _ => (x, y),
        };

    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final (destinationX, destinationY) = destination(x, y, width, height);
        output[destinationY * outputWidth + destinationX] =
            bytes[y * width + x];
      }
    }

    // Rotate chroma as a grid of 2-byte VU samples. Rotating V and U bytes
    // independently would swap their semantic order and corrupt the colors.
    final chromaWidth = width ~/ 2;
    final chromaHeight = height ~/ 2;
    final outputChromaWidth = outputWidth ~/ 2;
    for (var y = 0; y < chromaHeight; y++) {
      for (var x = 0; x < chromaWidth; x++) {
        final (destinationX, destinationY) = destination(x, y, chromaWidth, chromaHeight);
        final sourceIndex =
            sourceLumaSize + (y * chromaWidth + x) * 2;
        final outputIndex =
            outputLumaSize + (destinationY * outputChromaWidth + destinationX) * 2;
        output[outputIndex] = bytes[sourceIndex];
        output[outputIndex + 1] = bytes[sourceIndex + 1];
      }
    }

    return UprightNv21Frame(
      bytes: output,
      width: outputWidth,
      height: outputHeight,
    );
  }
}
