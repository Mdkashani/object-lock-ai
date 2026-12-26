import 'dart:ui';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:camera/camera.dart';
import 'package:flutter_litert/flutter_litert.dart';

enum FaceMaskStatus { mask, noMask }
class FaceMaskObservation {
  const FaceMaskObservation({required this.bounds, required this.status, required this.confidence});
  final Rect bounds;
  final FaceMaskStatus status;
  final double confidence;
}

class FaceMaskDetectionEngine {
  static const int inputWidth = 260, inputHeight = 260, anchorCount = 5972;
  static const double confidenceThreshold = 0.8, iouThreshold = 0.7;
  static const List<List<int>> featureSizes = [[33,33],[17,17],[9,9],[5,5],[3,3]];
  static const List<List<double>> anchorSizes = [[0.04,0.056],[0.08,0.11],[0.16,0.22],[0.32,0.45],[0.64,0.72]];
  static const List<double> anchorRatios = [1,0.62,0.42];
  static final List<Float32List> _anchors = _generateAnchors();
  Interpreter? _interpreter;
  IsolateInterpreter? _isolateInterpreter;
  int? _boxesIndex, _scoresIndex;
  bool get isInitialized => _interpreter != null;

  Future<void> initialize() async {
    if (_interpreter != null) return;
    final interpreter = await Interpreter.fromAsset('assets/models/face_mask_detection.tflite');
    final inputShape = interpreter.getInputTensor(0).shape;
    if (inputShape.toString() != '[1, 260, 260, 3]') {
      interpreter.close();
      throw StateError('Unexpected mask input shape: $inputShape');
    }
    final outputs = interpreter.getOutputTensors();
    for (var i=0; i<outputs.length; i++) {
      final shape = outputs[i].shape;
      if (shape.toString() == '[1, 5972, 4]') _boxesIndex=i;
      if (shape.toString() == '[1, 5972, 2]') _scoresIndex=i;
    }
    if (_boxesIndex == null || _scoresIndex == null) {
      interpreter.close();
      throw StateError('Unexpected mask output shapes: ${outputs.map((t) => t.shape.toString()).join(',')}');
    }
    try {
      _isolateInterpreter = await IsolateInterpreter.create(
        address: interpreter.address,
        debugName: 'ObjectLockMaskDetector',
      );
      _interpreter = interpreter;
    } catch (_) {
      interpreter.close();
      rethrow;
    }
  }

  Future<List<FaceMaskObservation>> detect(CameraImage image, {required CameraFrameRotation? rotation}) async {
    final interpreter=_interpreter;
    final isolate=_isolateInterpreter;
    if (interpreter==null || isolate==null) throw StateError('Initialize mask detector first.');
    if (image.format.group != ImageFormatGroup.yuv420 || image.planes.length<3) {
      throw ArgumentError('Mask detector requires three-plane YUV420 frames.');
    }
    final input=_preprocess(image,rotation);
    final boxes=Float32List(anchorCount*4), scores=Float32List(anchorCount*2);
    await isolate.runForMultipleInputs(<Object>[input], <int,Object>{_boxesIndex!:boxes,_scoresIndex!:scores});
    return decodeOutputs(boxes:boxes,scores:scores,originalWidth:image.width,originalHeight:image.height,rotation:rotation);
  }

  static Float32List _preprocess(CameraImage image, CameraFrameRotation? rotation) {
    final width = image.width;
    final height = image.height;
    final swap = rotation == CameraFrameRotation.cw90 ||
        rotation == CameraFrameRotation.cw270;
    final rotatedWidth = swap ? height : width;
    final rotatedHeight = swap ? width : height;
    final yPlane = image.planes[0];
    final uPlane = image.planes[1];
    final vPlane = image.planes[2];

    (double, double, double) sampleYuv(int x, int y) {
      final yColumnOffset = x * (yPlane.bytesPerPixel ?? 1);
      final chromaX = x ~/ 2;
      final chromaY = y ~/ 2;
      final uColumnOffset = chromaX * (uPlane.bytesPerPixel ?? 1);
      final vColumnOffset = chromaX * (vPlane.bytesPerPixel ?? 1);
      final yIndex = y * yPlane.bytesPerRow + yColumnOffset;
      final uIndex = chromaY * uPlane.bytesPerRow + uColumnOffset;
      final vIndex = chromaY * vPlane.bytesPerRow + vColumnOffset;
      if (yColumnOffset >= yPlane.bytesPerRow ||
          uColumnOffset >= uPlane.bytesPerRow ||
          vColumnOffset >= vPlane.bytesPerRow ||
          yIndex >= yPlane.bytes.length ||
          uIndex >= uPlane.bytes.length ||
          vIndex >= vPlane.bytes.length) {
        throw ArgumentError('Camera YUV plane data is shorter than its declared strides.');
      }
      final luminance = 1.164 * math.max(0, yPlane.bytes[yIndex] - 16);
      final u = (uPlane.bytes[uIndex] - 128).toDouble();
      final v = (vPlane.bytes[vIndex] - 128).toDouble();
      return (
        (luminance + 1.596 * v).clamp(0, 255).toDouble(),
        (luminance - 0.392 * u - 0.813 * v).clamp(0, 255).toDouble(),
        (luminance + 2.017 * u).clamp(0, 255).toDouble(),
      );
    }

    final output = Float32List(inputWidth * inputHeight * 3);
    var out = 0;
    for (var outputY = 0; outputY < inputHeight; outputY++) {
      final rotatedY = ((outputY + 0.5) * rotatedHeight / inputHeight - 0.5)
          .clamp(0, rotatedHeight - 1)
          .toDouble();
      for (var outputX = 0; outputX < inputWidth; outputX++) {
        final rotatedX = ((outputX + 0.5) * rotatedWidth / inputWidth - 0.5)
            .clamp(0, rotatedWidth - 1)
            .toDouble();
        late final double sourceX;
        late final double sourceY;
        switch (rotation) {
          case CameraFrameRotation.cw90:
            sourceX = rotatedY;
            sourceY = height - 1 - rotatedX;
          case CameraFrameRotation.cw180:
            sourceX = width - 1 - rotatedX;
            sourceY = height - 1 - rotatedY;
          case CameraFrameRotation.cw270:
            sourceX = width - 1 - rotatedY;
            sourceY = rotatedX;
          case null:
            sourceX = rotatedX;
            sourceY = rotatedY;
        }

        final x0 = sourceX.floor();
        final y0 = sourceY.floor();
        final x1 = math.min(width - 1, x0 + 1).toInt();
        final y1 = math.min(height - 1, y0 + 1).toInt();
        final dx = sourceX - x0;
        final dy = sourceY - y0;
        final topLeft = sampleYuv(x0, y0);
        final topRight = sampleYuv(x1, y0);
        final bottomLeft = sampleYuv(x0, y1);
        final bottomRight = sampleYuv(x1, y1);

        double interpolate(double a, double b, double c, double d) {
          final top = a * (1 - dx) + b * dx;
          final bottom = c * (1 - dx) + d * dx;
          return (top * (1 - dy) + bottom * dy) / 255;
        }

        output[out++] = interpolate(topLeft.$1, topRight.$1, bottomLeft.$1, bottomRight.$1);
        output[out++] = interpolate(topLeft.$2, topRight.$2, bottomLeft.$2, bottomRight.$2);
        output[out++] = interpolate(topLeft.$3, topRight.$3, bottomLeft.$3, bottomRight.$3);
      }
    }
    return output;
  }

  static List<FaceMaskObservation> decodeOutputs({
    required Float32List boxes, required Float32List scores,
    required int originalWidth, required int originalHeight,
    required CameraFrameRotation? rotation,
  }) {
    if(boxes.length!=anchorCount*4 || scores.length!=anchorCount*2) throw ArgumentError('Invalid mask output buffer shape.');
    final swap=rotation==CameraFrameRotation.cw90 || rotation==CameraFrameRotation.cw270;
    final rw=swap?originalHeight:originalWidth,rh=swap?originalWidth:originalHeight;
    final candidates=<_Candidate>[];
    for(var i=0;i<anchorCount;i++) {
      final s0=scores[i*2],s1=scores[i*2+1];
      if(!s0.isFinite||!s1.isFinite) continue;
      final confidence=math.max(s0,s1).toDouble();
      if(confidence<=confidenceThreshold) continue;
      final a=_anchors[i],o=i*4;
      final dx=boxes[o]*0.1,dy=boxes[o+1]*0.1,dw=boxes[o+2]*0.2,dh=boxes[o+3]*0.2;
      if(![dx,dy,dw,dh].every((v)=>v.isFinite)||dw.abs()>10||dh.abs()>10) continue;
      final aw=a[2]-a[0],ah=a[3]-a[1];
      final cx=(a[0]+a[2])/2+dx*aw,cy=(a[1]+a[3])/2+dy*ah;
      final bw=math.exp(dw)*aw,bh=math.exp(dh)*ah;
      final rect=Rect.fromLTRB(
        ((cx-bw/2)*rw-22).clamp(0,rw).toDouble(),
        ((cy-bh/2)*rh-22).clamp(0,rh).toDouble(),
        ((cx+bw/2)*rw+22).clamp(0,rw).toDouble(),
        ((cy+bh/2)*rh+22).clamp(0,rh).toDouble(),
      );
      if(rect.width<2||rect.height<2) continue;
      candidates.add(_Candidate(rect,confidence,s0>=s1?FaceMaskStatus.mask:FaceMaskStatus.noMask));
    }
    candidates.sort((a,b)=>b.confidence.compareTo(a.confidence));
    final kept=<_Candidate>[];
    for(final item in candidates) {
      if(kept.every((other)=>_iou(item.rect,other.rect)<=iouThreshold)) kept.add(item);
    }
    return List.unmodifiable(kept.map((item) {
      final r=item.rect;
      final p=[
        _inverse(r.left,r.top,originalWidth,originalHeight,rotation),
        _inverse(r.right,r.top,originalWidth,originalHeight,rotation),
        _inverse(r.left,r.bottom,originalWidth,originalHeight,rotation),
        _inverse(r.right,r.bottom,originalWidth,originalHeight,rotation),
      ];
      final xs=p.map((v)=>v.dx),ys=p.map((v)=>v.dy);
      return FaceMaskObservation(
        bounds:Rect.fromLTRB(xs.reduce((a,b)=>math.min(a,b).toDouble()).clamp(0,originalWidth).toDouble(),ys.reduce((a,b)=>math.min(a,b).toDouble()).clamp(0,originalHeight).toDouble(),xs.reduce((a,b)=>math.max(a,b).toDouble()).clamp(0,originalWidth).toDouble(),ys.reduce((a,b)=>math.max(a,b).toDouble()).clamp(0,originalHeight).toDouble()),
        status:item.status,confidence:item.confidence);
    }));
  }

  static Offset _inverse(double x,double y,int w,int h,CameraFrameRotation? r) {
    switch(r) {
      case CameraFrameRotation.cw90: return Offset(y,h-x);
      case CameraFrameRotation.cw180: return Offset(w-x,h-y);
      case CameraFrameRotation.cw270: return Offset(w-y,x);
      case null: return Offset(x,y);
    }
  }
  static double _iou(Rect a,Rect b) {
    final i=a.intersect(b); if(i.isEmpty)return 0;
    final area=i.width*i.height,union=a.width*a.height+b.width*b.height-area;
    return union<=0?0:area/union;
  }
  static List<Float32List> _generateAnchors() {
    final out=<Float32List>[];
    for(var level=0;level<featureSizes.length;level++) {
      final f=featureSizes[level],scales=anchorSizes[level];
      final widths=<double>[],heights=<double>[];
      for(final scale in scales) {widths.add(scale*math.sqrt(anchorRatios.first));heights.add(scale/math.sqrt(anchorRatios.first));}
      for(final ratio in anchorRatios.skip(1)) {widths.add(scales.first*math.sqrt(ratio));heights.add(scales.first/math.sqrt(ratio));}
      for (var y = 0; y < f[1]; y++) {
        for (var x = 0; x < f[0]; x++) {
          final cx = (x + 0.5) / f[0], cy = (y + 0.5) / f[1];
          for (var a = 0; a < widths.length; a++) {
            out.add(Float32List.fromList([
              cx - widths[a] / 2,
              cy - heights[a] / 2,
              cx + widths[a] / 2,
              cy + heights[a] / 2,
            ]));
          }
        }
      }
    }
    if (out.length != anchorCount) {
      throw StateError('Unexpected generated mask anchor count: ${out.length}');
    }
    return out;
  }
  static int get generatedAnchorCount=>_anchors.length;
  Future<void> dispose() async {
    final isolate = _isolateInterpreter;
    final interpreter = _interpreter;
    _isolateInterpreter = null;
    _interpreter = null;
    await isolate?.close();
    interpreter?.close();
  }
}
class _Candidate {
  const _Candidate(this.rect,this.confidence,this.status);
  final Rect rect; final double confidence; final FaceMaskStatus status;
}
