import 'package:flutter/foundation.dart';

import '../ports/application_dependencies.dart';
import '../../../infrastructure/ai/application_dependencies.dart';
import '../domain/coverage_batch.dart';
import '../ports/ai_provider.dart';
import '../domain/cancel_token.dart';
import '../domain/coverage_models.dart';
import '../../../infrastructure/ai/coverage_verdict_store.dart';

/// Marks verdicts synthesized when the API omitted a path from its response.
const kIncompleteCoverageSource = 'file:incomplete';

/// English fallback; UI should localize via [kIncompleteCoverageSource].
const kIncompleteVerdictReason =
    'AI response did not include this path (incomplete batch).';

List<AiCandidate> coverageRowsToCandidates(List<CoverageRow> rows) {
  return rows
      .map(
        (row) => AiCandidate(
          path: row.path,
          sizeBytes: row.sizeBytes,
          isDir: row.kind == CoverageRowKind.group,
          childCount: row.memberCount,
          cleanupSource: row.cleanupSource,
          cleanupHint: row.cleanupHint,
          retentionDays: row.retentionDays,
        ),
      )
      .toList(growable: false);
}

String coverageSourceForRow(CoverageRow row) =>
    row.kind == CoverageRowKind.group ? 'group:${row.path}' : 'file';

CoverageVerdict coverageVerdictForRow(
  CoverageRow row,
  AiVerdict verdict, {
  String? coverageSource,
}) => CoverageVerdict(
  path: row.path,
  verdict: verdict.verdict,
  confidence: verdict.confidence,
  reason: verdict.reason,
  coverageSource: coverageSource ?? coverageSourceForRow(row),
  sizeBytes: row.sizeBytes,
  groupMemberCount: row.memberCount,
);

AnalyzeBatch createCoverageAnalyzeBatch({
  required AiProvider provider,
  CancelToken? cancelToken,
  AiApplicationDependencies? dependencies,
}) {
  final effects = dependencies ?? createAiApplicationDependencies();
  return (rows) async {
    if (kDebugMode && rows.isNotEmpty) {
      debugPrint(
        'Coverage AI: flat batch ${rows.length} row(s), '
        'first=${rows.first.path}',
      );
    }
    final candidates = coverageRowsToCandidates(rows);
    final result = await provider.analyze(candidates, cancelToken: cancelToken);
    if (rows.isNotEmpty && result.verdicts.isEmpty) {
      throw CoverageAnalyzeException(
        'empty verdict list for ${rows.length} rows',
        creditsCharged: result.credits,
      );
    }
    final byPath = {
      for (final verdict in result.verdicts) verdict.path: verdict,
    };
    final mapped = <CoverageVerdict>[];
    for (final row in rows) {
      final verdict = byPath[row.path];
      if (verdict == null) {
        mapped.add(
          coverageVerdictForRow(
            row,
            AiVerdict(
              path: row.path,
              verdict: 'review_needed',
              confidence: 'low',
              reason: kIncompleteVerdictReason,
            ),
            coverageSource: kIncompleteCoverageSource,
          ),
        );
        continue;
      }
      mapped.add(coverageVerdictForRow(row, verdict));
    }
    await effects.recordUsage?.call(provider, result);
    return BatchOutcome(
      usage: BatchUsage(tokens: result.tokens, credits: result.credits),
      verdicts: mapped,
    );
  };
}

class CoverageAnalyzeException implements Exception {
  CoverageAnalyzeException(this.message, {this.creditsCharged = 0});

  final String message;
  final int creditsCharged;

  @override
  String toString() => message;
}
