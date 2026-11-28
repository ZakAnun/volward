import 'coverage_models.dart';
import 'coverage_verdict.dart';

class BatchUsage {
  const BatchUsage({required this.tokens, required this.credits});

  final int tokens;
  final int credits;
}

class BatchOutcome {
  const BatchOutcome({required this.usage, required this.verdicts});

  final BatchUsage usage;
  final List<CoverageVerdict> verdicts;
}

typedef AnalyzeBatch = Future<BatchOutcome> Function(List<CoverageRow> rows);

typedef AnalyzeTreeBatch =
    Future<BatchOutcome> Function(List<CoverageTreeNode> nodes);
