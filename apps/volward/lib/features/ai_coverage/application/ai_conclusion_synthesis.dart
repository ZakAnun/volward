import '../domain/ai_conclusion_synthesis_models.dart';
export '../domain/ai_conclusion_synthesis_models.dart';

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../domain/ai_values.dart';
import '../presentation/ai_result_overview.dart';

/// Builds the Stage B request from P1 overview data and the same build input
/// used to produce the overview (keeps [root_label] / scan flags aligned).
AiConclusionSynthesisRequest buildConclusionSynthesisRequest({
  required AiAnalysisConclusionOverview overview,
  required AiResultOverviewBuildInput buildInput,
  required String analysisSessionId,
  required String locale,
}) {
  assert(
    overview.rootPath == buildInput.rootPath,
    'overview rootPath must match buildInput.rootPath',
  );
  return AiConclusionSynthesisRequest(
    analysisSessionId: analysisSessionId,
    locale: locale,
    rootLabel: buildInput.targetLabel,
    scan: AiConclusionSynthesisScan(
      rootPath: buildInput.rootPath,
      truncated: buildInput.truncated,
      fullCoverage: buildInput.fullCoverage,
    ),
    totals: AiConclusionSynthesisTotals(
      safeBytes: overview.safeBytes,
      reviewCount: overview.reviewCount,
      keepCount: overview.keepCount,
      analyzedItemCount: overview.analyzedItemCount,
      analyzedTotalBytes: overview.analyzedTotalBytes,
      rootSizeBytes: overview.rootSizeBytes,
      shareOfRootPct: overview.shareOfRootPct,
    ),
    directories: overview.directories
        .map(AiConclusionSynthesisDirectory.fromOverviewDirectory)
        .toList(growable: false),
  );
}

/// Stable cache key for synthesized narrative text (overview stats + verdict reasons).
String conclusionContentHash(
  AiAnalysisConclusionOverview overview,
  Iterable<AiVerdict> verdicts,
) {
  final payload = _conclusionHashPayload(overview, verdicts);
  final encoded = jsonEncode(payload);
  return sha256.convert(utf8.encode(encoded)).toString();
}

Map<String, dynamic> _conclusionHashPayload(
  AiAnalysisConclusionOverview overview,
  Iterable<AiVerdict> verdicts,
) {
  final sortedVerdicts = verdicts.toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  return {
    'overview': {
      'root_path': overview.rootPath,
      'safe_bytes': overview.safeBytes,
      'review_count': overview.reviewCount,
      'keep_count': overview.keepCount,
      'analyzed_item_count': overview.analyzedItemCount,
      'analyzed_total_bytes': overview.analyzedTotalBytes,
      'root_size_bytes': overview.rootSizeBytes,
      'share_of_root_pct': overview.shareOfRootPct,
      'truncated': overview.truncated,
      'full_coverage': overview.fullCoverage,
      'directories': overview.directories
          .map(
            (dir) => {
              'path': dir.path,
              'safe_bytes': dir.safeBytes,
              'review_count': dir.reviewCount,
              'keep_count': dir.keepCount,
              'share_of_safe_pct': dir.shareOfSafePct,
              'reason_highlights': dir.reasonHighlights,
            },
          )
          .toList(growable: false),
    },
    'verdicts': [
      for (final verdict in sortedVerdicts)
        if (verdict.verdict != 'unanalyzed')
          {
            'path': verdict.path,
            'verdict': verdict.verdict,
            'confidence': verdict.confidence,
            'reason': verdict.reason,
          },
    ],
  };
}
