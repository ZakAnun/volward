import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:volward/core/session/candidate_materializer.dart';
import 'package:volward/core/session/native_engine_lifetime.dart';
import 'package:volward/snapshot_catalog.dart';
import 'package:volward/volward_session.dart';

void main() {
  test('native candidate work holds engine until polling drains', () async {
    final lifetime = NativeEngineLifetime();
    final poll = Completer<void>();
    var building = true;
    var freed = 0;
    final reader = CandidateMaterializer(
      lifetime: lifetime,
      hasAsyncApi: true,
      buildSync: (_) => 'fallback',
      start: (_) => 'started',
      isBuilding: () => building,
      takeSpill: () => '/tmp/candidates.json',
      getInline: () => null,
      wait: (_) => poll.future,
    );
    final pending = reader.load('snapshot');
    lifetime.close(() => freed++);
    expect(freed, 0);
    building = false;
    poll.complete();
    expect(await pending, 'spill:/tmp/candidates.json');
    expect(freed, 1);
    await expectLater(reader.load('later'), throwsStateError);
  });

  test(
    'missing async API preserves synchronous fallback and native errors',
    () async {
      final reader = CandidateMaterializer(
        lifetime: NativeEngineLifetime(),
        hasAsyncApi: false,
        buildSync: (id) => 'sync:$id',
        start: (_) => throw StateError('unused'),
        isBuilding: () => false,
        takeSpill: () => null,
        getInline: () => null,
      );
      expect(await reader.load('s'), 'sync:s');
    },
  );

  test('timeout returns while native drain retains the engine', () async {
    final lifetime = NativeEngineLifetime();
    final poll = Completer<void>();
    var building = true;
    var freed = 0;
    var tick = 0;
    final reader = CandidateMaterializer(
      lifetime: lifetime,
      hasAsyncApi: true,
      buildTimeout: Duration.zero,
      now: () => DateTime.fromMillisecondsSinceEpoch(tick++),
      buildSync: (_) => null,
      start: (_) => 'started',
      isBuilding: () => building,
      takeSpill: () => null,
      getInline: () => null,
      wait: (_) => poll.future,
    );
    expect(
      await reader.load('s'),
      startsWith('error:ai candidates build timed out'),
    );
    lifetime.close(() => freed++);
    expect(freed, 0);
    building = false;
    poll.complete();
    await Future<void>.delayed(Duration.zero);
    expect(freed, 1);
  });

  test('dispose only unregisters the current compatibility reader', () {
    final old = VolwardSession.test();
    final current = VolwardSession.test();
    VolwardSession.instance = old;
    VolwardSession.instance = current;
    old.dispose();
    expect(identical(SnapshotCatalog.legacyReader, current), isTrue);
    current.dispose();
    expect(SnapshotCatalog.legacyReader, isNull);
    expect(VolwardSession.instance, isNull);
  });
}
