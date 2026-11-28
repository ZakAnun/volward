import 'dart:async';
import '../../../core/contracts/scan_contracts.dart';

/// Owns startup admission and stale-result protection independently of widgets.
class BrowseStartupController {
  BrowseStartupController({bool Function()? isMounted})
    : _isMounted = isMounted ?? _yes;
  static bool _yes() => true;
  final bool Function() _isMounted;
  Object? _owner;
  Object? _pending;
  int generation = 0;
  int? _started;
  bool _disposed = false;
  Completer<bool> rootGate = Completer<bool>();

  int bind(Object owner) {
    _owner = owner;
    _pending = owner;
    return ++generation;
  }

  void invalidate() {
    generation++;
    _owner = null;
    _pending = null;
  }

  bool isCurrent(Object owner, int token) =>
      !_disposed &&
      _isMounted() &&
      identical(_owner, owner) &&
      token == generation;
  bool isPending(Object owner) =>
      identical(_pending, owner) && identical(_owner, owner);
  void dispose() {
    _disposed = true;
    invalidate();
    if (!rootGate.isCompleted) rootGate.complete(false);
  }

  Future<void> run({
    required Object owner,
    required int generation,
    required ScanLifecycle scan,
    required String Function() refreshTargetPath,
    required bool Function() ready,
    String Function()? currentRoot,
    required void Function(String root) onRoot,
    required void Function() onRestored,
    required Future<void> Function() onAutoScan,
    required void Function() onPrefetch,
    required void Function() onFinished,
    required void Function(Object error, StackTrace stack, String phase)
    onError,
  }) async {
    if (!isCurrent(owner, generation) || _started == generation) return;
    _started = generation;
    final gate = rootGate;
    var restoreStarted = false;
    bool current() => isCurrent(owner, generation);
    Future<void> restore(String root) async {
      try {
        await scan.restoreCachedSnapshotIfNeeded();
      } catch (error, stack) {
        if (current()) {
          onError(error, stack, 'restore');
          onPrefetch();
        }
        return;
      }
      if (!current()) return;
      if (ready() &&
          !scan.scanning &&
          scan.hasSnapshotFileApi &&
          (currentRoot?.call() ?? root).isNotEmpty &&
          !scan.hasAuthoritativeSnapshotForCurrentRoot) {
        unawaited(onAutoScan());
      }
      onPrefetch();
      onRestored();
    }

    try {
      await scan.loadSessionStateIfNeeded();
      if (!current()) return;
      final root = await scan.resolveStartupRoot();
      if (!current()) return;
      onRoot(root);
      if (identical(gate, rootGate) && !gate.isCompleted) gate.complete(true);
      if (root.isNotEmpty) {
        if (refreshTargetPath() != root) scan.setScanRoots([root]);
        await scan.previewTarget(expectedGeneration: scan.rootSwitchGeneration);
        if (!current()) return;
        restoreStarted = true;
        unawaited(restore(root));
      }
    } catch (error, stack) {
      if (current()) onError(error, stack, 'startup');
    } finally {
      if (current()) {
        if (identical(gate, rootGate) && !gate.isCompleted) gate.complete(true);
        _pending = null;
        onFinished();
        if (!restoreStarted) onPrefetch();
      }
    }
  }
}
