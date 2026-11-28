import '../features/ai_coverage/domain/ai_values.dart';
export '../features/ai_coverage/domain/ai_values.dart';

import 'ai_conclusion_synthesis.dart';
import '../features/ai_coverage/domain/cancel_token.dart';
import '../features/ai_coverage/domain/coverage_models.dart';

abstract interface class AiProvider {
  Future<AnalyzeResult> analyze(
    List<AiCandidate> candidates, {
    CancelToken? cancelToken,
  });
  Future<AiConclusionSynthesisResponse> synthesizeConclusion(
    AiConclusionSynthesisRequest request, {
    CancelToken? cancelToken,
  });
  Future<AiQuotaInfo?> queryQuota();
}

abstract interface class TreeAiProvider {
  Future<AnalyzeResult> analyzeTreeNodes(
    List<CoverageTreeNode> nodes, {
    CancelToken? cancelToken,
  });
}
