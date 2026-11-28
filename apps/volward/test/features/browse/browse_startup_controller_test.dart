import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:volward/core/contracts/scan_contracts.dart';
import 'package:volward/features/browse/controllers/browse_startup_controller.dart';

class _Scan extends Fake implements ScanLifecycle {
  Completer<void>? loadGate;
  final restoreGate = Completer<void>();
  final calls = <String>[];
  @override
  Future<void> loadSessionStateIfNeeded() async {
    calls.add('load');
    await loadGate?.future;
  }

  @override
  Future<String> resolveStartupRoot() async => '/root';
  @override
  void setScanRoots(List<String> roots) {
    calls.add('roots');
  }

  @override
  int get rootSwitchGeneration => 3;
  @override
  Future<void> previewTarget({int? expectedGeneration}) async {
    calls.add('preview:$expectedGeneration');
  }

  @override
  Future<void> restoreCachedSnapshotIfNeeded() {
    calls.add('restore');
    return restoreGate.future;
  }

  @override
  bool get scanning => false;
  @override
  bool get hasSnapshotFileApi => true;
  @override
  bool get hasAuthoritativeSnapshotForCurrentRoot => false;
}

Future<void> _run(
  BrowseStartupController controller,
  Object owner,
  int generation,
  _Scan scan,
  List<String> events,
) => controller.run(
  owner: owner,
  generation: generation,
  scan: scan,
  refreshTargetPath: () => '/root',
  ready: () => true,
  onRoot: (root) => events.add(root),
  onRestored: () => events.add('restored'),
  onAutoScan: () async {
    events.add('scan');
  },
  onPrefetch: () => events.add('prefetch'),
  onFinished: () => events.add('finished'),
  onError: (error, stack, phase) => events.add('error:$phase'),
);

void main() {
  test(
    'preview opens gate while restore stays in background, starts once',
    () async {
      final controller = BrowseStartupController();
      final scan = _Scan();
      final owner = Object();
      final events = <String>[];
      final generation = controller.bind(owner);
      await _run(controller, owner, generation, scan, events);
      expect(await controller.rootGate.future, isTrue);
      expect(scan.calls, ['load', 'preview:3', 'restore']);
      expect(events, ['/root', 'finished']);
      await _run(controller, owner, generation, scan, events);
      expect(scan.calls.where((v) => v == 'load'), hasLength(1));
      scan.restoreGate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(events, ['/root', 'finished', 'scan', 'prefetch', 'restored']);
      controller.dispose();
    },
  );

  test(
    'replacement ignores old deferred startup and dispose rejects restore',
    () async {
      final controller = BrowseStartupController();
      final events = <String>[];
      final first = _Scan()..loadGate = Completer<void>();
      final old = Object();
      final pending = _run(
        controller,
        old,
        controller.bind(old),
        first,
        events,
      );
      controller.invalidate();
      first.loadGate!.complete();
      await pending;
      expect(events, isEmpty);
      final next = Object();
      final second = _Scan();
      await _run(controller, next, controller.bind(next), second, events);
      controller.dispose();
      second.restoreGate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(events, ['/root', 'finished']);
    },
  );
}
