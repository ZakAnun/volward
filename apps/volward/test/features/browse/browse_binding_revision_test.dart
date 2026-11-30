import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:volward/features/browse/controllers/session_subscription.dart';
import 'package:volward/features/browse/controllers/browse_update_policy.dart';

void main() {
  test('replacement retires old listener and attaches new one only once', () {
    final first = ChangeNotifier();
    final second = ChangeNotifier();
    var calls = 0;
    final binding = SessionSubscription<ChangeNotifier>(
      add: (source, listener) => source.addListener(listener),
      remove: (source, listener) => source.removeListener(listener),
      listener: () => calls++,
    );
    binding.replace(first);
    binding.listen();
    binding.listen();
    first.notifyListeners();
    expect(calls, 1);
    binding.replace(second);
    first.notifyListeners();
    second.notifyListeners();
    expect(calls, 1);
    binding.listen();
    second.notifyListeners();
    expect(calls, 2);
    binding.dispose();
    second.notifyListeners();
    expect(calls, 2);
    first.dispose();
    second.dispose();
  });

  test('catalog change refreshes even if snapshot identity is unchanged', () {
    final revision = BrowseDataRevision();
    expect(
      revision
          .observe(
            snapshotId: 's',
            catalogVersion: 1,
            targetPreviewChanged: false,
          )
          .dataChanged,
      isTrue,
    );
    final changed = revision.observe(
      snapshotId: 's',
      catalogVersion: 2,
      targetPreviewChanged: false,
    );
    expect(changed.snapshotChanged, isFalse);
    expect(changed.catalogChanged, isTrue);
    expect(
      revision
          .observe(
            snapshotId: 's',
            catalogVersion: 2,
            targetPreviewChanged: false,
          )
          .dataChanged,
      isFalse,
    );
    expect(
      revision
          .observe(
            snapshotId: null,
            catalogVersion: 2,
            targetPreviewChanged: true,
          )
          .dataChanged,
      isTrue,
    );
    expect(revision.snapshotId, 's');
  });
}
