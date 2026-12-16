import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/engines/identity/face_embedding_engine.dart';

void main() {
  group('FaceEmbeddingEngine', () {
    test('accepts only finite 256-dimensional embeddings', () {
      expect(
        FaceEmbeddingEngine.isValidEmbedding(Float32List(256)..[0] = 1),
        isTrue,
      );
      expect(FaceEmbeddingEngine.isValidEmbedding(Float32List(256)), isFalse);
      expect(
        FaceEmbeddingEngine.isValidEmbedding(Float32List(128)),
        isFalse,
      );

      final invalid = Float32List(256)..[17] = double.nan;
      expect(FaceEmbeddingEngine.isValidEmbedding(invalid), isFalse);
    });

    test('compares normalized embeddings by cosine similarity', () {
      final a = Float32List(256)..[0] = 1;
      final same = Float32List(256)..[0] = 1;
      final orthogonal = Float32List(256)..[1] = 1;

      expect(FaceEmbeddingEngine.similarity(a, same), closeTo(1, 1e-6));
      expect(FaceEmbeddingEngine.similarity(a, orthogonal), closeTo(0, 1e-6));
    });

    test('requires an explicit valid threshold for identity decisions', () {
      final a = Float32List(256)..[0] = 1;
      final same = Float32List(256)..[0] = 1;

      expect(
        () => FaceEmbeddingEngine.matches(a, same, threshold: 1.01),
        throwsArgumentError,
      );
      expect(
        FaceEmbeddingEngine.matches(a, same, threshold: 0.99),
        isTrue,
      );
    });
  });
}
