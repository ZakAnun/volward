import 'ai_values.dart';

/// One first-level directory (or scan root) rollup for the conclusions page.
class AiDirectoryConclusion {
  const AiDirectoryConclusion({
    required this.path,
    required this.displayLabel,
    required this.safeBytes,
    required this.reviewCount,
    required this.keepCount,
    required this.shareOfSafePct,
    required this.reasonHighlights,
  });

  final String path;
  final String displayLabel;
  final int safeBytes;
  final int reviewCount;
  final int keepCount;

  /// Share of total reclaimable bytes across all directories (0–100).
  final double shareOfSafePct;
  final List<String> reasonHighlights;
}

/// Deterministic rollup shown before the full results list (P1).
class AiAnalysisConclusionOverview {
  const AiAnalysisConclusionOverview({
    required this.targetLabel,
    required this.rootPath,
    required this.safeBytes,
    required this.reviewCount,
    required this.keepCount,
    required this.analyzedItemCount,
    required this.analyzedTotalBytes,
    required this.rootSizeBytes,
    required this.shareOfRootPct,
    required this.truncated,
    required this.fullCoverage,
    required this.directories,
    this.localSafeCount = 0,
    this.aiSafeCount = 0,
    this.localKeepCount = 0,
    this.aiKeepCount = 0,
  });

  final String targetLabel;
  final String rootPath;
  final int safeBytes;
  final int reviewCount;
  final int keepCount;
  final int analyzedItemCount;
  final int analyzedTotalBytes;

  /// Scan root size when known; otherwise sum of sized verdict paths.
  final int rootSizeBytes;

  /// [safeBytes] / [rootSizeBytes] when denominator &gt; 0.
  final double? shareOfRootPct;
  final bool truncated;
  final bool fullCoverage;
  final List<AiDirectoryConclusion> directories;

  /// Source-aware totals used to keep local rules distinct from AI verdicts.
  final int localSafeCount;
  final int aiSafeCount;
  final int localKeepCount;
  final int aiKeepCount;
}

class AiResultOverviewBuildInput {
  const AiResultOverviewBuildInput({
    required this.targetLabel,
    required this.rootPath,
    required this.verdicts,
    required this.sizeByPath,
    this.rootSizeBytesHint,
    this.truncated = false,
    this.fullCoverage = false,
    this.maxDirectories = 8,
    this.isPendingReview,
    this.analyzedItemCountOverride,
    this.analyzedTotalBytesOverride,
  });

  final String targetLabel;
  final String rootPath;
  final Iterable<AiVerdict> verdicts;
  final Map<String, int> sizeByPath;
  final int? rootSizeBytesHint;
  final bool truncated;
  final bool fullCoverage;
  final int maxDirectories;
  final bool Function(AiVerdict verdict)? isPendingReview;
  final int? analyzedItemCountOverride;
  final int? analyzedTotalBytesOverride;
}
