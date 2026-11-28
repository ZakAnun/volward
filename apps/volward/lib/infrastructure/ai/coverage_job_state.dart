import 'dart:convert';
import 'dart:io';
import '../../features/ai_coverage/domain/coverage_job_state.dart';
export '../../features/ai_coverage/domain/coverage_job_state.dart';

class CoverageJobStateStore {
  CoverageJobStateStore(this.directory);

  final Directory directory;

  File _fileFor(String snapshotId) =>
      File('${directory.path}/ai_coverage_job_$snapshotId.json');

  Future<void> save(CoverageJobState state) async {
    await directory.create(recursive: true);
    final file = _fileFor(state.snapshotId);
    final temp = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    await temp.writeAsString(jsonEncode(state.toJson()), flush: true);
    await temp.rename(file.path);
  }

  Future<CoverageJobState?> load(String snapshotId) async {
    final result = await loadResult(snapshotId);
    if (result.error != null) {
      throw CoverageJobStateCorruptException(result.error!);
    }
    return result.state;
  }

  Future<({CoverageJobState? state, String? error})> loadResult(
    String snapshotId,
  ) async {
    final file = _fileFor(snapshotId);
    if (!await file.exists()) return (state: null, error: null);
    try {
      final decoded = jsonDecode(await file.readAsString());
      return (
        state: CoverageJobState.fromJson(
          Map<String, dynamic>.from(decoded as Map),
        ),
        error: null,
      );
    } catch (error) {
      return (state: null, error: 'coverage checkpoint is corrupt: $error');
    }
  }
}
