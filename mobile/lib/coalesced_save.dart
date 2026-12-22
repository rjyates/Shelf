import 'dart:async';

/// Runs saves one at a time and keeps the latest value that arrived meanwhile.
///
/// A reader page turn or audiobook tick that lands while a save is in flight
/// used to be dropped. The in-flight save then finished with the older place.
class CoalescedSave<T> {
  var _busy = false;
  var _hasPending = false;
  T? _pending;
  Future<void> Function(T value)? _save;
  final _waiters = <Completer<void>>[];

  Future<void> submit(T value, Future<void> Function(T value) save) {
    final waiter = Completer<void>();
    _waiters.add(waiter);
    _pending = value;
    _hasPending = true;
    _save = save;
    if (!_busy) {
      unawaited(_drain());
    }
    return waiter.future;
  }

  Future<void> _drain() async {
    _busy = true;
    try {
      while (_hasPending) {
        final value = _pending as T;
        final save = _save!;
        _hasPending = false;
        await save(value);
      }
      for (final waiter in _waiters) {
        if (!waiter.isCompleted) waiter.complete();
      }
      _waiters.clear();
    } catch (error, stack) {
      // A later value is still pending; keep waiters until that save finishes.
      if (!_hasPending) {
        for (final waiter in _waiters) {
          if (!waiter.isCompleted) waiter.completeError(error, stack);
        }
        _waiters.clear();
      }
    } finally {
      _busy = false;
      if (_hasPending) unawaited(_drain());
    }
  }
}

/// Whether a queued location should still be sent after the catalogue loads.
///
/// A queued place behind the server is stale when this device already saved a
/// later place, or when this install has no record of that later save. A rewind
/// queued after the last successful save is kept.
bool shouldFlushQueuedLocation({
  required double queuedPercentage,
  required double serverPercentage,
  required DateTime? queuedAt,
  required DateTime? lastSuccessfulSaveAt,
}) {
  if (queuedPercentage + 1e-9 >= serverPercentage) return true;
  if (lastSuccessfulSaveAt == null || queuedAt == null) return false;
  return queuedAt.isAfter(lastSuccessfulSaveAt);
}
