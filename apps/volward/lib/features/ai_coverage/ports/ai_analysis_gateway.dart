import '../../../capabilities/capability_models.dart';
import '../domain/ai_settings.dart';
import 'ai_provider.dart';

abstract interface class AiAnalysisGateway {
  Future<AiMode> getMode();
  Future<AiProvider?> resolveProvider();
  Future<bool> isPrivacyAccepted();
  Future<void> setPrivacyAccepted(bool value);
  Future<ByokTokenUsageTotals> recordByokTokenUsage({
    required int inputTokens,
    required int outputTokens,
    required int totalTokens,
    required bool estimated,
    required bool partial,
  });
  Future<String?> buildCandidates(String snapshotId);
  String? loadResult(String key);
  bool saveResult(String snapshotId, String resultJson);
  Future<CapabilityAnalysisResult> analyzeCapability({
    required String snapshotId,
    required Capability capability,
    AnalysisOptions? options,
  });
  Future<Map<String, dynamic>> deleteEntries(
    List<String> targets, {
    String? snapshotId,
    bool dryRun = false,
    bool rescanAfterDelete = false,
  });
}

/// Coverage reads used while rendering an AI analysis workspace.
abstract interface class AiWorkspaceCoverage {
  bool get sessionReady;
  bool get hasCoverageApi;
  Future<int> backfillLocalVerdicts(String snapshotId, String storeDirectory);
}
