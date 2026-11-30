import 'package:flutter_test/flutter_test.dart';
import 'package:volward/ai/ai_provider.dart' as legacy;
import 'package:volward/ai/ai_coverage_job_controller.dart' as controller;
import 'package:volward/ai/coverage_verdict_store.dart' as store;
import 'package:volward/features/ai_coverage/domain/ai_values.dart' as domain;
import 'package:volward/features/ai_coverage/domain/coverage_batch.dart'
    as batch;
import 'package:volward/features/ai_coverage/domain/coverage_verdict.dart'
    as verdict;

void main() {
  test(
    'canonical values preserve legacy type identity and candidate wire keys',
    () {
      const domain.AiCandidate candidate = legacy.AiCandidate(
        path: '/cache',
        sizeBytes: 42,
        isDir: false,
        memberPaths: ['/cache/a'],
        cleanupSource: 'local',
        retentionDays: 7,
      );
      expect(candidate.toJson(), {
        'path': '/cache',
        'size_bytes': 42,
        'is_dir': false,
        'cleanup_source': 'local',
        'retention_days': 7,
        'member_paths': ['/cache/a'],
      });
      expect(identical(domain.AiVerdict, legacy.AiVerdict), isTrue);
      expect(identical(domain.AnalyzeResult, legacy.AnalyzeResult), isTrue);
    },
  );

  test(
    'batch values and persisted verdicts remain compatible across old entries',
    () {
      final verdict.CoverageVerdict value = store.CoverageVerdict.fromJson({
        'path': '/a',
        'verdict': 'keep',
        'confidence': 'high',
        'reason': 'protected',
        'coverage_source': 'local:scope',
        'size_bytes': 12,
        'group_member_count': 2,
      });
      final batch.BatchOutcome outcome = controller.BatchOutcome(
        usage: const controller.BatchUsage(tokens: 5, credits: 1),
        verdicts: [value],
      );
      expect(outcome.usage.tokens, 5);
      expect(outcome.usage.credits, 1);
      expect(
        store.CoverageVerdict.fromJson(
          outcome.verdicts.single.toJson(),
        ).toJson(),
        value.toJson(),
      );
      expect(identical(batch.BatchOutcome, controller.BatchOutcome), isTrue);
      expect(identical(verdict.CoverageVerdict, store.CoverageVerdict), isTrue);
    },
  );
}
