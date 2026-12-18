import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'face_embedding_engine.dart';

/// Minimal key-value contract so identity persistence can be tested without
/// invoking Android Keystore or a platform channel.
abstract interface class SecureStringStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Production adapter backed by platform encrypted secure storage.
class FlutterSecureStringStore implements SecureStringStore {
  FlutterSecureStringStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class FaceIdentityConsentException implements Exception {
  const FaceIdentityConsentException();

  @override
  String toString() =>
      'Explicit consent is required before storing biometric face data.';
}

class FaceIdentityRecord {
  FaceIdentityRecord({
    required this.id,
    required this.name,
    required this.embedding,
    required this.modelVersion,
    required this.createdAt,
  });

  final String id;
  final String name;
  final Float32List embedding;
  final String modelVersion;
  final DateTime createdAt;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'embedding': embedding.toList(growable: false),
        'modelVersion': modelVersion,
        'createdAt': createdAt.toUtc().toIso8601String(),
      };

  factory FaceIdentityRecord.fromJson(Map<String, Object?> json) {
    final rawEmbedding = json['embedding'];
    if (rawEmbedding is! List || rawEmbedding.length != 256) {
      throw const FormatException('Stored face embedding has an invalid shape.');
    }
    final values = Float32List(256);
    for (var index = 0; index < rawEmbedding.length; index++) {
      final value = rawEmbedding[index];
      if (value is! num || !value.toDouble().isFinite) {
        throw const FormatException('Stored face embedding contains invalid values.');
      }
      values[index] = value.toDouble();
    }
    if (!FaceEmbeddingEngine.isValidEmbedding(values)) {
      throw const FormatException('Stored face embedding is not a valid vector.');
    }

    final id = json['id'];
    final name = json['name'];
    final modelVersion = json['modelVersion'];
    final createdAt = json['createdAt'];
    if (id is! String ||
        id.trim().isEmpty ||
        name is! String ||
        name.trim().isEmpty ||
        modelVersion is! String ||
        modelVersion.trim().isEmpty ||
        createdAt is! String) {
      throw const FormatException('Stored face identity metadata is invalid.');
    }
    final parsedDate = DateTime.tryParse(createdAt);
    if (parsedDate == null) {
      throw const FormatException('Stored face identity timestamp is invalid.');
    }

    return FaceIdentityRecord(
      id: id,
      name: name,
      embedding: values,
      modelVersion: modelVersion,
      createdAt: parsedDate,
    );
  }
}

class FaceIdentityMatch {
  const FaceIdentityMatch({
    required this.record,
    required this.similarity,
  });

  final FaceIdentityRecord record;
  final double similarity;
}

/// Consent-based, encrypted, on-device storage for enrolled face identities.
///
/// This repository does not capture faces or infer consent. Its caller must
/// obtain explicit, informed consent before calling [enroll]. Embeddings from
/// different model versions are never compared.
class FaceIdentityRepository {
  FaceIdentityRepository({required SecureStringStore storage})
      : _storage = storage;

  static const String currentModelVersion =
      'intel-face-reidentification-retail-0095-v1';
  static const String _storageKey = 'object_lock_ai.face_identities.v1';

  final SecureStringStore _storage;
  List<FaceIdentityRecord>? _cachedRecords;

  Future<List<FaceIdentityRecord>> list() async {
    final cached = _cachedRecords;
    if (cached != null) return cached;

    final raw = await _storage.read(_storageKey);
    if (raw == null || raw.isEmpty) {
      _cachedRecords = const [];
      return _cachedRecords!;
    }

    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw const FormatException('Stored face identity collection is invalid.');
    }
    _cachedRecords = List.unmodifiable(decoded.map((item) {
      if (item is! Map) {
        throw const FormatException('Stored face identity entry is invalid.');
      }
      return FaceIdentityRecord.fromJson(Map<String, Object?>.from(item));
    }));
    return _cachedRecords!;
  }

  Future<void> enroll({
    required String id,
    required String name,
    required Float32List embedding,
    required bool consentGranted,
  }) async {
    if (!consentGranted) throw const FaceIdentityConsentException();
    final normalizedId = id.trim();
    final normalizedName = name.trim();
    if (normalizedId.isEmpty || normalizedName.isEmpty) {
      throw ArgumentError('Identity ID and display name must not be empty.');
    }
    if (!FaceEmbeddingEngine.isValidEmbedding(embedding)) {
      throw ArgumentError.value(
        embedding,
        'embedding',
        'Must be a finite, non-zero 256-dimensional vector.',
      );
    }

    final records = (await list()).toList();
    if (records.any((record) => record.id == normalizedId)) {
      throw StateError('An identity with this ID is already enrolled.');
    }

    records.add(FaceIdentityRecord(
      id: normalizedId,
      name: normalizedName,
      embedding: Float32List.fromList(embedding),
      modelVersion: currentModelVersion,
      createdAt: DateTime.now().toUtc(),
    ));
    await _write(records);
  }

  Future<void> rename(String id, String name) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty) throw ArgumentError.value(name, 'name', 'Display name must not be empty.');
    final records = (await list()).toList();
    final index = records.indexWhere((record) => record.id == id);
    if (index < 0) throw StateError('Identity not found.');
    final current = records[index];
    records[index] = FaceIdentityRecord(id: current.id, name: normalizedName, embedding: current.embedding, modelVersion: current.modelVersion, createdAt: current.createdAt);
    await _write(records);
  }

  Future<void> delete(String id) async {
    final records = (await list()).toList();
    records.removeWhere((record) => record.id == id);
    if (records.isEmpty) {
      await _storage.delete(_storageKey);
      _cachedRecords = const [];
    } else {
      await _write(records);
    }
  }

  Future<void> clear() async {
    await _storage.delete(_storageKey);
    _cachedRecords = const [];
  }

  Future<List<FaceIdentityMatch>> findMatches(
    Float32List embedding, {
    required double threshold,
  }) async {
    if (!FaceEmbeddingEngine.isValidEmbedding(embedding)) {
      throw ArgumentError.value(embedding, 'embedding', 'Invalid face embedding.');
    }
    if (!threshold.isFinite || threshold < 0 || threshold > 1) {
      throw ArgumentError.value(
        threshold,
        'threshold',
        'Must be between 0 and 1.',
      );
    }

    final records = (await list()).toList();
    final matches = <FaceIdentityMatch>[];
    for (final record in records) {
      if (record.modelVersion != currentModelVersion) continue;
      final similarity =
          FaceEmbeddingEngine.similarity(embedding, record.embedding);
      if (similarity >= threshold) {
        matches.add(FaceIdentityMatch(
          record: record,
          similarity: similarity,
        ));
      }
    }
    matches.sort((a, b) => b.similarity.compareTo(a.similarity));
    return List.unmodifiable(matches);
  }

  Future<void> _write(List<FaceIdentityRecord> records) async {
    final encoded = jsonEncode(records.map((record) => record.toJson()).toList());
    await _storage.write(_storageKey, encoded);
    _cachedRecords = List.unmodifiable(records);
  }
}
