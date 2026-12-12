/// Coordinates one asynchronous resource across concurrent acquire/dispose calls.
///
/// Concurrent [acquire] calls share one creation. If [dispose] races with
/// creation, disposal waits for the creation future and releases the resulting
/// resource exactly once. A later [acquire] may create a fresh resource.
class AsyncResource<T extends Object> {
  AsyncResource({
    required Future<T> Function() create,
    required Future<void> Function(T value) dispose,
  })  : _create = create,
        _disposeValue = dispose;

  final Future<T> Function() _create;
  final Future<void> Function(T value) _disposeValue;

  T? _value;
  Future<T>? _creation;
  Future<T>? _initialization;
  Future<void>? _disposing;
  int _generation = 0;

  /// The currently initialized value, or null while unavailable.
  T? get value => _value;

  /// Returns the active resource, creating it once when necessary.
  Future<T> acquire() async {
    final disposing = _disposing;
    if (disposing != null) {
      await disposing;
    }

    final current = _value;
    if (current != null) return current;

    final pending = _initialization;
    if (pending != null) return pending;

    final generation = _generation;
    final creation = _create();
    _creation = creation;
    final initialization = _completeInitialization(creation, generation);
    _initialization = initialization;

    try {
      return await initialization;
    } finally {
      if (identical(_initialization, initialization)) {
        _initialization = null;
      }
      if (identical(_creation, creation)) {
        _creation = null;
      }
    }
  }

  Future<T> _completeInitialization(
    Future<T> creation,
    int generation,
  ) async {
    final created = await creation;
    if (generation != _generation) {
      throw StateError('Resource was disposed during initialization.');
    }
    _value = created;
    return created;
  }

  /// Waits for any in-flight creation, then disposes its result exactly once.
  Future<void> dispose() {
    final pendingDisposal = _disposing;
    if (pendingDisposal != null) return pendingDisposal;

    _generation++;
    final creation = _creation;
    final current = _value;

    late final Future<void> disposal;
    disposal = _disposePending(creation, current).whenComplete(() {
      if (identical(_creation, creation)) _creation = null;
      _initialization = null;
      _value = null;
      if (identical(_disposing, disposal)) _disposing = null;
    });
    _disposing = disposal;
    return disposal;
  }

  Future<void> _disposePending(
    Future<T>? creation,
    T? current,
  ) async {
    T? target = current;
    if (creation != null) {
      try {
        target = await creation;
      } catch (_) {
        // Creation failed; there is no resource to release.
      }
    }
    if (target != null) {
      await _disposeValue(target);
    }
  }
}
