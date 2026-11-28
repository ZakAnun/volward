enum AiMode { off, byok, platform }

class ByokTokenUsageTotals {
  const ByokTokenUsageTotals({
    required this.inputTokens,
    required this.outputTokens,
    required this.totalTokens,
    required this.analysisCount,
    required this.estimatedAnalysisCount,
    required this.partialAnalysisCount,
    required this.updatedAtMs,
  });

  static const empty = ByokTokenUsageTotals(
    inputTokens: 0,
    outputTokens: 0,
    totalTokens: 0,
    analysisCount: 0,
    estimatedAnalysisCount: 0,
    partialAnalysisCount: 0,
    updatedAtMs: 0,
  );

  final int inputTokens;
  final int outputTokens;
  final int totalTokens;
  final int analysisCount;
  final int estimatedAnalysisCount;
  final int partialAnalysisCount;
  final int updatedAtMs;
}

const defaultCoverageBudgetTokens = 500000;
const defaultCoverageBudgetCredits = 100;
