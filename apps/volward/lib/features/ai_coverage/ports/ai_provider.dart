import '../domain/ai_values.dart';
export '../domain/ai_values.dart';

import '../domain/ai_conclusion_synthesis_models.dart';
import '../domain/cancel_token.dart';
import '../domain/coverage_models.dart';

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
