import 'dart:async';
import 'native_engine_lifetime.dart';

/// Polls an injected native candidate job without owning an engine or cache.
/// The admitted borrower keeps its engine alive until the result is consumed.
class CandidateMaterializer {
  CandidateMaterializer({
    required this.lifetime,
    required this.hasAsyncApi,
    required this.buildSync,
    required this.start,
    required this.isBuilding,
    required this.takeSpill,
    required this.getInline,
    Future<void> Function(Duration)? wait,
    DateTime Function()? now,
    this.buildTimeout = const Duration(minutes: 60),
    void Function(String)? log,
    void Function(String)? diagnostic,
  }) : now = now ?? DateTime.now,
       wait = wait ?? Future<void>.delayed,
       log = log ?? _ignore,
       diagnostic = diagnostic ?? _ignore;

  final NativeEngineLifetime lifetime;
  final Duration buildTimeout;
  final DateTime Function() now;
  final bool hasAsyncApi;
  final String? Function(String) buildSync;
  final String? Function(String) start;
  final bool Function() isBuilding;
  final String? Function() takeSpill;
  final String? Function() getInline;
  final Future<void> Function(Duration) wait;
  final void Function(String) log;
  final void Function(String) diagnostic;
  static void _ignore(String _) {}

  Future<String?> load(String snapshotId) async {
    final lease = lifetime.scope();
    try {
      return await _load(snapshotId, lease);
    } finally {
      lease.release();
    }
  }

  Future<String?> _load(String snapshotId, NativeEngineLease lease) async {
    if (!hasAsyncApi) {
      diagnostic(
        'Volward: sync buildAiCandidatesJson (missing async FFI symbols — rebuild Rust dylib)',
      );
      return buildSync(snapshotId);
    }
    const busyStartWatchdog = Duration(minutes: 5);
    final busyStartedAt = now();
    log('candidates build start snapshot=$snapshotId');
    while (true) {
      final started = start(snapshotId);
      if (started == null) {
        log('candidates build fallback to sync FFI');
        return buildSync(snapshotId);
      }
      if (started.startsWith('error:')) return started;
      if (started.startsWith('busy:')) {
        if (now().difference(busyStartedAt) > busyStartWatchdog) {
          return 'error:ai candidates build busy (prior build did not finish)';
        }
        await wait(const Duration(milliseconds: 50));
        continue;
      }
      break;
    }
    final buildWaitStarted = now();
    var lastHeartbeat = buildWaitStarted;
    while (isBuilding()) {
      final currentTime = now();
      if (currentTime.difference(buildWaitStarted) > buildTimeout) {
        // Preserve the caller timeout while keeping native work alive until
        // it actually stops. This child lease remains admitted during dispose.
        final release = lease.retain();
        unawaited(() async {
          try {
            while (isBuilding()) {
              await wait(const Duration(milliseconds: 40));
            }
          } finally {
            release();
          }
        }());
        return 'error:ai candidates build timed out after ${buildTimeout.inMinutes} minutes';
      }
      if (currentTime.difference(lastHeartbeat) >= const Duration(seconds: 5)) {
        log(
          'candidates build still running ${currentTime.difference(buildWaitStarted).inSeconds}s (large index scans can take several minutes)',
        );
        lastHeartbeat = currentTime;
      }
      await wait(const Duration(milliseconds: 40));
    }
    log(
      'candidates build native finished in ${now().difference(buildWaitStarted).inSeconds}s',
    );
    final spill = takeSpill();
    if (spill != null && spill.isNotEmpty && !spill.startsWith('error:')) {
      return 'spill:$spill';
    }
    final inline = getInline();
    if (inline != null &&
        inline.length > 512 * 1024 &&
        !inline.startsWith('error:')) {
      diagnostic(
        'Volward: large inline candidates payload (${inline.length} bytes) — prefer async spill build; UI may stutter',
      );
    }
    return inline;
  }
}
