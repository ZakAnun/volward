import 'dart:convert';
import 'dart:io';

/// Serializes read/modify/write transactions for each settings path.
class SettingsRepository {
  SettingsRepository(File file)
    : file = File(file.absolute.uri.normalizePath().toFilePath());
  final File file;
  static final Map<String, Future<void>> _tails = {};
  static int _sequence = 0;

  Future<Map<String, dynamic>> read() async {
    await _tails[file.path];
    return _read();
  }

  Future<Map<String, dynamic>> _read() async {
    if (!await file.exists()) return {};
    final value = jsonDecode(await file.readAsString());
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Settings must be a JSON object');
    }
    return value;
  }

  Future<void> update(void Function(Map<String, dynamic>) change) {
    final operation = (_tails[file.path] ?? Future<void>.value()).then((
      _,
    ) async {
      final map = await _read();
      change(map);
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.$pid.${_sequence++}.tmp');
      try {
        await temporary.writeAsString(jsonEncode(map), flush: true);
        await temporary.rename(file.path);
      } finally {
        if (await temporary.exists()) await temporary.delete();
      }
    });
    final tail = operation.then<void>(
      (_) {},
      onError: (Object e, StackTrace s) {},
    );
    _tails[file.path] = tail;
    tail.then((_) {
      if (identical(_tails[file.path], tail)) _tails.remove(file.path);
    });
    return operation;
  }
}
