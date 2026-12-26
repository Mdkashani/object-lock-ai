import 'dart:math' as math;
import 'dart:typed_data';

import 'nv21_frame_rotator.dart';

/// Resizes packed NV21 frames while keeping VU chroma samples paired.
class Nv21FrameResizer {
  const Nv21FrameResizer._();

  static UprightNv21Frame? resize({
    required Uint8List bytes,
    required int width,
    required int height,
    int minimumWidth = 480,
    int minimumHeight = 360,
    int maximumDimension = 1920,
  }) {
    if (width <= 0 ||
        height <= 0 ||
        width.isOdd ||
        height.isOdd ||
        bytes.length != width * height * 3 ~/ 2 ||
        minimumWidth <= 0 ||
        minimumHeight <= 0 ||
        minimumWidth.isOdd ||
        minimumHeight.isOdd ||
        maximumDimension < 2 ||
        maximumDimension.isOdd) {
      return null;
    }

    final scale = math.max(
      minimumWidth / width,
      minimumHeight / height,
    ).toDouble();
    final cappedScale = math.min(
      scale,
      maximumDimension / math.max(width, height),
    ).toDouble();
    final outputWidth = math.max(
      2,
      ((width * cappedScale).round() ~/ 2) * 2,
    ).toInt();
    final outputHeight = math.max(
      2,
      ((height * cappedScale).round() ~/ 2) * 2,
    ).toInt();

    if (outputWidth == width && outputHeight == height) {
      return UprightNv21Frame(bytes: bytes, width: width, height: height);
    }

    final output = Uint8List(outputWidth * outputHeight * 3 ~/ 2);
    for (var y = 0; y < outputHeight; y++) {
      final sourceY = math.min(
        height - 1,
        (y * height / outputHeight).floor(),
      ).toInt();
      for (var x = 0; x < outputWidth; x++) {
        final sourceX = math.min(
          width - 1,
          (x * width / outputWidth).floor(),
        ).toInt();
        output[y * outputWidth + x] = bytes[sourceY * width + sourceX];
      }
    }

    final sourceChromaWidth = width ~/ 2;
    final sourceChromaHeight = height ~/ 2;
    final outputChromaWidth = outputWidth ~/ 2;
    final outputChromaHeight = outputHeight ~/ 2;
    final sourceChromaStart = width * height;
    final outputChromaStart = outputWidth * outputHeight;
    for (var y = 0; y < outputChromaHeight; y++) {
      final sourceY = math.min(
        sourceChromaHeight - 1,
        (y * sourceChromaHeight / outputChromaHeight).floor(),
      ).toInt();
      for (var x = 0; x < outputChromaWidth; x++) {
        final sourceX = math.min(
          sourceChromaWidth - 1,
          (x * sourceChromaWidth / outputChromaWidth).floor(),
        ).toInt();
        final sourceIndex =
            sourceChromaStart + (sourceY * sourceChromaWidth + sourceX) * 2;
        final outputIndex =
            outputChromaStart + (y * outputChromaWidth + x) * 2;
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
