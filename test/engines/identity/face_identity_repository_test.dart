import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/engines/identity/face_identity_repository.dart';

class MemorySecureStore implements SecureStringStore {
  final Map<String, String> values = {};
  int readCount = 0;

  @override
  Future<String?> read(String key) async {
    readCount++;
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

void main() {
  group('FaceIdentityRepository', () {
    late MemorySecureStore storage;
    late FaceIdentityRepository repository;

    setUp(() {
      storage = MemorySecureStore();
      repository = FaceIdentityRepository(storage: storage);
    });

    test('requires explicit consent before biometric enrollment', () async {
      await expectLater(
        repository.enroll(
          id: 'person-1',
          name: 'Mostafa',
          embedding: Float32List(256)..[0] = 1,
          consentGranted: false,
        ),
        throwsA(isA<FaceIdentityConsentException>()),
      );
      expect(storage.values, isEmpty);
    });

    test('persists and restores a named identity with its model version', () async {
      final embedding = Float32List(256)..[0] = 1;
      await repository.enroll(
        id: 'person-1',
        name: '  Mostafa  ',
        embedding: embedding,
        consentGranted: true,
      );

      final restored = await repository.list();

      expect(restored, hasLength(1));
      expect(restored.single.id, 'person-1');
      expect(restored.single.name, 'Mostafa');
      expect(restored.single.embedding, orderedEquals(embedding));
      expect(restored.single.modelVersion, FaceIdentityRepository.currentModelVersion);
    });

    test('rejects duplicate identity IDs instead of silently overwriting', () async {
      await repository.enroll(
        id: 'person-1',
        name: 'First',
        embedding: Float32List(256)..[0] = 1,
        consentGranted: true,
      );

      await expectLater(
        repository.enroll(
          id: 'person-1',
          name: 'Second',
          embedding: Float32List(256)..[1] = 1,
          consentGranted: true,
        ),
        throwsA(isA<StateError>()),
      );
      expect((await repository.list()).single.name, 'First');
    });

    test('matches only same-version embeddings above explicit threshold', () async {
      await repository.enroll(
        id: 'person-1',
        name: 'Mostafa',
        embedding: Float32List(256)..[0] = 1,
        consentGranted: true,
      );

      final matches = await repository.findMatches(
        Float32List(256)..[0] = 1,
        threshold: 0.99,
      );

      expect(matches, hasLength(1));
      expect(matches.single.record.id, 'person-1');
      expect(matches.single.similarity, closeTo(1, 1e-6));
    });

    test('caches secure storage reads between live matching frames', () async {
      await repository.list();
      await repository.list();
      await repository.findMatches(
        Float32List(256)..[0] = 1,
        threshold: 0.99,
      );

      expect(storage.readCount, 1);
    });

    test('renames an enrolled identity without changing its biometric template', () async {
      final embedding = Float32List(256)..[0] = 1;
      await repository.enroll(id: 'person-1', name: 'Old name', embedding: embedding, consentGranted: true);
      await repository.rename('person-1', '  New name  ');
      final renamed = (await repository.list()).single;
      expect(renamed.name, 'New name');
      expect(renamed.embedding, orderedEquals(embedding));
      expect(renamed.id, 'person-1');
    });

    test('rejects empty rename and unknown identity', () async {
      await expectLater(repository.rename('missing', 'Name'), throwsA(isA<StateError>()));
      await expectLater(repository.rename('missing', '  '), throwsA(isA<ArgumentError>()));
    });

    test('deletes an enrolled identity from secure storage', () async {
      await repository.enroll(
        id: 'person-1',
        name: 'Mostafa',
        embedding: Float32List(256)..[0] = 1,
        consentGranted: true,
      );

      await repository.delete('person-1');

      expect(await repository.list(), isEmpty);
    });
  });
}
