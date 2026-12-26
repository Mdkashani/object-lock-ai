import 'dart:typed_data';

/// A stride-aware view over one plane of a YUV420 camera frame.
class Yuv420PlaneData {
  const Yuv420PlaneData({
    required this.bytes,
    required this.bytesPerRow,
    required this.bytesPerPixel,
  });

  final Uint8List bytes;
  final int bytesPerRow;
  final int bytesPerPixel;
}

/// Converts three YUV420 planes to Android NV21 (Y followed by VU chroma).
class Yuv420Nv21Converter {
  const Yuv420Nv21Converter._();

  static Uint8List? convert({
    required int width,
    required int height,
    required Yuv420PlaneData y,
    required Yuv420PlaneData u,
    required Yuv420PlaneData v,
  }) {
    if (width <= 0 ||
        height <= 0 ||
        width.isOdd ||
        height.isOdd ||
        !_validPlane(y) ||
        !_validPlane(u) ||
        !_validPlane(v)) {
      return null;
    }

    final chromaWidth = width ~/ 2;
    final chromaHeight = height ~/ 2;
    final ySize = width * height;
    final output = Uint8List(ySize + chromaWidth * chromaHeight * 2);

    for (var row = 0; row < height; row++) {
      for (var column = 0; column < width; column++) {
        final index = _index(y, column, row);
        if (index == null) return null;
        output[row * width + column] = y.bytes[index];
      }
    }

    var outputIndex = ySize;
    for (var row = 0; row < chromaHeight; row++) {
      for (var column = 0; column < chromaWidth; column++) {
        final uIndex = _index(u, column, row);
        final vIndex = _index(v, column, row);
        if (uIndex == null || vIndex == null) return null;
        output[outputIndex++] = v.bytes[vIndex];
        output[outputIndex++] = u.bytes[uIndex];
      }
    }
    return output;
  }

  static bool _validPlane(Yuv420PlaneData plane) =>
      plane.bytesPerRow > 0 && plane.bytesPerPixel > 0;

  static int? _index(Yuv420PlaneData plane, int column, int row) {
    if (column < 0 ||
        row < 0 ||
        plane.bytesPerRow <= 0 ||
        plane.bytesPerPixel <= 0) {
      return null;
    }
    final columnOffset = column * plane.bytesPerPixel;
    // Do not let an undersized row stride silently read the next row.
    if (columnOffset >= plane.bytesPerRow) return null;
    final index = row * plane.bytesPerRow + columnOffset;
    return index >= 0 && index < plane.bytes.length ? index : null;
  }
}
