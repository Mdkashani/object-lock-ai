import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/engines/detection/face_mask_detection_engine.dart';
void main(){
 group('FaceMaskDetectionEngine',(){
  test('generates expected SSD anchor count',()=>expect(FaceMaskDetectionEngine.generatedAnchorCount,5972));
  test('rejects malformed output buffers',()=>expect(()=>FaceMaskDetectionEngine.decodeOutputs(boxes:Float32List(8),scores:Float32List(8),originalWidth:640,originalHeight:480,rotation:null),throwsArgumentError));
  test('returns empty result for low confidence outputs',()=>expect(FaceMaskDetectionEngine.decodeOutputs(boxes:Float32List(5972*4),scores:Float32List(5972*2),originalWidth:640,originalHeight:480,rotation:null),isEmpty));
  test('decodes mask class and keeps bounds inside source image',(){
   final boxes=Float32List(5972*4),scores=Float32List(5972*2);
   scores[0]=0.95;scores[1]=0.05;
   final result=FaceMaskDetectionEngine.decodeOutputs(boxes:boxes,scores:scores,originalWidth:640,originalHeight:480,rotation:null);
   expect(result,hasLength(1));expect(result.single.status,FaceMaskStatus.mask);expect(result.single.confidence,closeTo(0.95,1e-6));
   expect(result.single.bounds.left,greaterThanOrEqualTo(0));expect(result.single.bounds.right,lessThanOrEqualTo(640));
  });
 });
}
