import 'ai_result_overview_models.dart';

const int aiConclusionSynthesisSchemaVersion = 2;

/// Scan context sent to conclusion synthesis (Stage B).
class AiConclusionSynthesisScan {
  const AiConclusionSynthesisScan({
    required this.rootPath,
    required this.truncated,
    required this.fullCoverage,
  });

  final String rootPath;
  final bool truncated;
  final bool fullCoverage;

  Map<String, dynamic> toJson() => {
    'root_path': rootPath,
    'truncated': truncated,
    'full_coverage': fullCoverage,
  };
}

/// Rollup totals for the whole analyzed scope.
class AiConclusionSynthesisTotals {
  const AiConclusionSynthesisTotals({
    required this.safeBytes,
    required this.reviewCount,
    required this.keepCount,
    required this.analyzedItemCount,
    required this.analyzedTotalBytes,
    required this.rootSizeBytes,
    this.shareOfRootPct,
  });

  final int safeBytes;
  final int reviewCount;
  final int keepCount;
  final int analyzedItemCount;
  final int analyzedTotalBytes;
  final int rootSizeBytes;
  final double? shareOfRootPct;

  Map<String, dynamic> toJson() => {
    'safe_bytes': safeBytes,
    'review_count': reviewCount,
    'keep_count': keepCount,
    'analyzed_item_count': analyzedItemCount,
    'analyzed_total_bytes': analyzedTotalBytes,
    'root_size_bytes': rootSizeBytes,
    if (shareOfRootPct != null) 'share_of_root_pct': shareOfRootPct,
  };
}

/// Per-directory rollup included in the synthesis user JSON.
class AiConclusionSynthesisDirectory {
  const AiConclusionSynthesisDirectory({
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
  final double shareOfSafePct;
  final List<String> reasonHighlights;

  Map<String, dynamic> toJson() => {
    'path': path,
    'display_label': displayLabel,
    'safe_bytes': safeBytes,
    'review_count': reviewCount,
    'keep_count': keepCount,
    'share_of_safe_pct': shareOfSafePct,
    'reason_highlights': reasonHighlights,
  };

  factory AiConclusionSynthesisDirectory.fromOverviewDirectory(
    AiDirectoryConclusion directory,
  ) => AiConclusionSynthesisDirectory(
    path: directory.path,
    displayLabel: directory.displayLabel,
    safeBytes: directory.safeBytes,
    reviewCount: directory.reviewCount,
    keepCount: directory.keepCount,
    shareOfSafePct: directory.shareOfSafePct,
    reasonHighlights: List<String>.from(directory.reasonHighlights),
  );
}

/// User JSON payload for POST `/v1/ai/synthesize-conclusion` (schema v2).
class AiConclusionSynthesisRequest {
  const AiConclusionSynthesisRequest({
    required this.analysisSessionId,
    required this.locale,
    required this.rootLabel,
    required this.scan,
    required this.totals,
    required this.directories,
    this.schemaVersion = aiConclusionSynthesisSchemaVersion,
  });

  final int schemaVersion;
  final String analysisSessionId;
  final String locale;
  final String rootLabel;
  final AiConclusionSynthesisScan scan;
  final AiConclusionSynthesisTotals totals;
  final List<AiConclusionSynthesisDirectory> directories;

  Map<String, dynamic> toJson() => {
    'schema_version': schemaVersion,
    'analysis_session_id': analysisSessionId,
    'locale': locale,
    'root_label': rootLabel,
    'scan': scan.toJson(),
    'totals': totals.toJson(),
    'directories': directories.map((d) => d.toJson()).toList(growable: false),
  };
}

class AiConclusionSynthesisResponse {
  const AiConclusionSynthesisResponse({required this.text});

  final String text;

  factory AiConclusionSynthesisResponse.fromJson(Map<String, dynamic> json) {
    return AiConclusionSynthesisResponse(text: json['text'] as String? ?? '');
  }
}
