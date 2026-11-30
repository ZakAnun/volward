import '../domain/ai_settings.dart';
import 'ai_provider.dart';
import 'ai_contract_api.dart';

abstract interface class AiApplicationSettings {
  Future<AiProvider?> resolveProvider(AiContract Function()? contractFactory);
  Future<({int tokens, int credits})> coverageBudgetForMode(AiMode mode);
  Future<int> resolveRunBudgetCredits({
    required int estimatedCredits,
    required int accountBalance,
  });
  Future<ByokTokenUsageTotals> addByokTokenUsage({
    required int inputTokens,
    required int outputTokens,
    required int totalTokens,
    required bool estimated,
    required bool partial,
  });
}

/// Side effects supplied by composition; owns no business/job state.
class AiApplicationDependencies {
  const AiApplicationDependencies({
    required this.settings,
    required this.track,
    this.recordUsage,
    this.providerKey,
    this.disposeProvider,
    this.platformBalance,
  });
  final AiApplicationSettings settings;
  final Future<void> Function(Object provider, AnalyzeResult result)?
  recordUsage;
  final String Function(AiProvider provider)? providerKey;
  final void Function(AiProvider provider)? disposeProvider;
  final Future<int> Function(AiProvider provider)? platformBalance;
  final Future<void> Function(String name, Map<String, Object?> props) track;
}
