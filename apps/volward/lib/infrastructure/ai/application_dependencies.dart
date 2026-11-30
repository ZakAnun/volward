import '../../analytics/analytics.dart';
import '../../features/ai_coverage/ports/application_dependencies.dart';
import '../../features/ai_coverage/ports/ai_contract_api.dart';
import '../../features/ai_coverage/ports/ai_provider.dart';
import 'ai_settings_store.dart';
import 'byok_ai_provider.dart';
import 'platform_ai_provider.dart';

/// Compatibility constructor defaults live here; callers may inject alternatives.
AiApplicationDependencies createAiApplicationDependencies() =>
    AiApplicationDependencies(
      settings: const _Settings(),
      providerKey: coverageProviderIdentity,
      disposeProvider: (provider) {
        if (provider is ByokAiProvider) provider.dispose();
        if (provider is PlatformAiProvider) provider.dispose();
      },
      platformBalance: (provider) async {
        if (provider is! PlatformAiProvider) return 0;
        await provider.queryQuota();
        return provider.lastCreditsRemaining ?? 0;
      },
      recordUsage: (provider, result) async {
        if (provider is ByokAiProvider) {
          await AiSettingsStore.instance.addByokTokenUsage(
            inputTokens: result.inputTokens,
            outputTokens: result.outputTokens,
            totalTokens: result.tokens,
            estimated: result.estimated,
            partial: false,
          );
        }
      },
      track: (name, props) => Analytics.instance.track(name, props),
    );

class _Settings implements AiApplicationSettings {
  const _Settings();
  @override
  Future<AiProvider?> resolveProvider(AiContract Function()? contractFactory) =>
      contractFactory == null
      ? AiSettingsStore.instance.resolveProvider()
      : AiSettingsStore.instance.resolveProviderWithContract(contractFactory);
  @override
  Future<({int tokens, int credits})> coverageBudgetForMode(AiMode mode) =>
      AiSettingsStore.instance.coverageBudgetForMode(mode);
  @override
  Future<int> resolveRunBudgetCredits({
    required int estimatedCredits,
    required int accountBalance,
  }) => AiSettingsStore.instance.resolveRunBudgetCredits(
    estimatedCredits: estimatedCredits,
    accountBalance: accountBalance,
  );
  @override
  Future<ByokTokenUsageTotals> addByokTokenUsage({
    required int inputTokens,
    required int outputTokens,
    required int totalTokens,
    required bool estimated,
    required bool partial,
  }) => AiSettingsStore.instance.addByokTokenUsage(
    inputTokens: inputTokens,
    outputTokens: outputTokens,
    totalTokens: totalTokens,
    estimated: estimated,
    partial: partial,
  );
}

String coverageProviderIdentity(AiProvider provider) {
  if (provider is ByokAiProvider) return 'byok:${provider.apiKey}';
  if (provider is PlatformAiProvider) return 'platform:${provider.token}';
  return '${provider.runtimeType}@${identityHashCode(provider)}';
}
