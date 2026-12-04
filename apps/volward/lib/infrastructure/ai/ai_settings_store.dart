import '../../features/ai_coverage/domain/ai_settings.dart';
export '../../features/ai_coverage/domain/ai_settings.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show min;

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../settings/settings_file.dart';
import '../../settings/settings_repository.dart';
import '../../features/ai_coverage/ports/ai_contract_api.dart';
import '../../features/ai_coverage/ports/ai_provider.dart';
import 'byok_ai_provider.dart';
import 'platform_ai_provider.dart';
import 'platform_auth_store.dart';
import 'session_ai_contract.dart';

class AiSettingsStore {
  AiSettingsStore._();
  static final AiSettingsStore instance = AiSettingsStore._();

  static const _kMode = 'ai_mode';
  static const _kPrivacyVersion = 'ai_privacy_accepted_version';
  static const _kProvider = 'ai_byok_provider';
  static const _kByokKeyName = 'volward_byok_api_key';
  static const _kCoverageBudgetTokens = 'ai_full_run_budget_tokens';
  static const _kCoverageBudgetCredits = 'ai_full_run_budget_credits';
  static const _kConclusionNarrativeEnabled = 'ai_conclusion_narrative_enabled';
  static const _kConclusionNarrativeAuto = 'ai_conclusion_narrative_auto';
  static const defaultCoverageBudgetTokens = 500000;

  /// Default Platform full-run cap: one basic Home analysis (scheme A, ~80×1.2).
  static const defaultCoverageBudgetCredits = 100;

  /// Platform default before Phase 1 credit redesign (2026-09-04 full-coverage spec).
  static const legacyCoverageBudgetCredits = 20;

  /// Previous default (2026-09). Treat 50 as the old default (not a custom cap)
  /// so Home full runs are not blocked below scheme A; custom values like 30 stay.
  static const legacyCoverageBudgetCreditsV2 = 50;

  /// Bumped to 2 when Platform mode shipped: paths now transit Volward servers.
  static const kCurrentPrivacyVersion = 2;

  @visibleForTesting
  File? settingsFileForTest;

  /// Prefer the legacy macOS keychain: Data Protection Keychain needs
  /// `keychain-access-groups` + a Mac App Development profile, which breaks
  /// Flutter CLI builds that omit `-allowProvisioningUpdates` (-34018 otherwise).
  final _secure = const FlutterSecureStorage(
    mOptions: MacOsOptions(useDataProtectionKeyChain: false),
  );

  File _settingsFile() => settingsFileForTest ?? sharedSettingsFile();

  File _byokUsageFile() =>
      File('${_settingsFile().parent.path}/ai_byok_usage.json');

  Future<void> _byokUsageWriteTail = Future<void>.value();

  Future<Map<String, dynamic>> _readMap() async {
    try {
      return await SettingsRepository(_settingsFile()).read();
    } catch (_) {
      // Preserve the existing read defaults; updates remain strict so a
      // malformed document is never overwritten with an empty preference map.
      return {};
    }
  }

  Future<void> _update(void Function(Map<String, dynamic>) change) =>
      SettingsRepository(_settingsFile()).update(change);

  Future<AiMode> getMode() async {
    final raw = (await _readMap())[_kMode];
    return switch (raw) {
      'byok' => AiMode.byok,
      'platform' => AiMode.platform,
      _ => AiMode.off,
    };
  }

  Future<void> setMode(AiMode mode) async {
    await _update((map) {
      map[_kMode] = mode.name;
    });
  }

  Future<bool> isPrivacyAccepted() async =>
      ((await _readMap())[_kPrivacyVersion] as int? ?? 0) >=
      kCurrentPrivacyVersion;

  Future<void> setPrivacyAccepted(bool value) async {
    await _update((map) {
      map[_kPrivacyVersion] = value ? kCurrentPrivacyVersion : 0;
      map.remove('ai_privacy_accepted'); // drop the legacy bool
    });
  }

  Future<String> getByokProvider() async =>
      (await _readMap())[_kProvider] as String? ?? 'deepseek';

  Future<void> setByokProvider(String provider) async {
    await _update((map) {
      map[_kProvider] = provider;
    });
  }

  Future<String?> getByokKey() => _secure.read(key: _kByokKeyName);
  Future<void> setByokKey(String key) =>
      _secure.write(key: _kByokKeyName, value: key);
  Future<void> clearByokKey() => _secure.delete(key: _kByokKeyName);

  Future<int> _coverageBudgetCreditsFromMap(Map<String, dynamic> map) async {
    final raw = (map[_kCoverageBudgetCredits] as num?)?.toInt();
    if (raw == legacyCoverageBudgetCredits ||
        raw == legacyCoverageBudgetCreditsV2) {
      map[_kCoverageBudgetCredits] = defaultCoverageBudgetCredits;
      await _update((current) {
        current[_kCoverageBudgetCredits] = defaultCoverageBudgetCredits;
      });
      return defaultCoverageBudgetCredits;
    }
    return raw ?? defaultCoverageBudgetCredits;
  }

  /// Reads both persisted caps for Settings UI (independent of current [AiMode]).
  Future<({int tokens, int credits})> loadCoverageBudgetSettings() async {
    var map = await _readMap();
    final rawTokens = (map[_kCoverageBudgetTokens] as num?)?.toInt();
    if (rawTokens != null && rawTokens > 0 && rawTokens < 1000) {
      map[_kCoverageBudgetTokens] = defaultCoverageBudgetTokens;
      await _update((current) {
        current[_kCoverageBudgetTokens] = defaultCoverageBudgetTokens;
      });
    }
    return (
      tokens: _coverageBudgetTokensFromMap(map),
      credits: await _coverageBudgetCreditsFromMap(map),
    );
  }

  int _coverageBudgetTokensFromMap(Map<String, dynamic> map) {
    final raw = (map[_kCoverageBudgetTokens] as num?)?.toInt();
    if (raw == null) return defaultCoverageBudgetTokens;
    if (raw > 0 && raw < 1000) {
      return defaultCoverageBudgetTokens;
    }
    return raw;
  }

  Future<({int tokens, int credits})> coverageBudgetForMode(AiMode mode) async {
    final budgets = await loadCoverageBudgetSettings();
    if (mode == AiMode.platform) {
      return (tokens: 0, credits: budgets.credits);
    }
    return (tokens: budgets.tokens, credits: 0);
  }

  Future<void> setCoverageBudgetTokens(int tokens) async {
    await _update((map) {
      map[_kCoverageBudgetTokens] = tokens;
    });
  }

  Future<void> setCoverageBudgetCredits(int credits) async {
    await _update((map) {
      map[_kCoverageBudgetCredits] = credits;
    });
  }

  Future<bool> conclusionNarrativeEnabled() async =>
      (await _readMap())[_kConclusionNarrativeEnabled] as bool? ?? false;

  Future<void> setConclusionNarrativeEnabled(bool value) async {
    await _update((map) {
      map[_kConclusionNarrativeEnabled] = value;
    });
  }

  Future<bool> conclusionNarrativeAuto() async =>
      (await _readMap())[_kConclusionNarrativeAuto] as bool? ?? true;

  Future<void> setConclusionNarrativeAuto(bool value) async {
    await _update((map) {
      map[_kConclusionNarrativeAuto] = value;
    });
  }

  Future<int> resolveRunBudgetCredits({
    required int estimatedCredits,
    required int accountBalance,
  }) async {
    final configured = await coverageBudgetForMode(AiMode.platform);
    final fromEstimate = (estimatedCredits * 1.2).ceil();
    final cap = configured.credits > 0
        ? configured.credits
        : defaultCoverageBudgetCredits;
    return [fromEstimate, accountBalance, cap].reduce(min);
  }

  Future<ByokTokenUsageTotals> getByokTokenUsageTotals() async {
    await _byokUsageWriteTail;
    return _readByokUsageTotals();
  }

  Future<ByokTokenUsageTotals> addByokTokenUsage({
    required int inputTokens,
    required int outputTokens,
    required int totalTokens,
    required bool estimated,
    required bool partial,
  }) async {
    final operation = _byokUsageWriteTail.then(
      (_) => _addByokTokenUsage(
        inputTokens: inputTokens,
        outputTokens: outputTokens,
        totalTokens: totalTokens,
        estimated: estimated,
        partial: partial,
      ),
    );
    _byokUsageWriteTail = operation.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );
    return operation;
  }

  Future<ByokTokenUsageTotals> _addByokTokenUsage({
    required int inputTokens,
    required int outputTokens,
    required int totalTokens,
    required bool estimated,
    required bool partial,
  }) async {
    final file = _byokUsageFile();
    await file.parent.create(recursive: true);
    final lockFile = File('${file.path}.lock');
    final lock = await lockFile.open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.exclusive);
      final current = await _readByokUsageTotals();
      final updated = ByokTokenUsageTotals(
        inputTokens: current.inputTokens + _nonNegativeInt(inputTokens),
        outputTokens: current.outputTokens + _nonNegativeInt(outputTokens),
        totalTokens: current.totalTokens + _nonNegativeInt(totalTokens),
        analysisCount: current.analysisCount + 1,
        estimatedAnalysisCount:
            current.estimatedAnalysisCount + (estimated ? 1 : 0),
        partialAnalysisCount: current.partialAnalysisCount + (partial ? 1 : 0),
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      final temporaryFile = File(
        '${file.path}.$pid.${Isolate.current.hashCode}.'
        '${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      await temporaryFile.writeAsString(
        jsonEncode({
          'input_tokens': updated.inputTokens,
          'output_tokens': updated.outputTokens,
          'total_tokens': updated.totalTokens,
          'analysis_count': updated.analysisCount,
          'estimated_analysis_count': updated.estimatedAnalysisCount,
          'partial_analysis_count': updated.partialAnalysisCount,
          'updated_at_ms': updated.updatedAtMs,
        }),
        flush: true,
      );
      try {
        await temporaryFile.rename(file.path);
      } catch (_) {
        if (await temporaryFile.exists()) await temporaryFile.delete();
        rethrow;
      }
      return updated;
    } finally {
      await lock.unlock();
      await lock.close();
    }
  }

  Future<ByokTokenUsageTotals> _readByokUsageTotals() async {
    final file = _byokUsageFile();
    if (!await file.exists()) return ByokTokenUsageTotals.empty;
    try {
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map) return ByokTokenUsageTotals.empty;
      return ByokTokenUsageTotals(
        inputTokens: _nonNegativeInt(raw['input_tokens']),
        outputTokens: _nonNegativeInt(raw['output_tokens']),
        totalTokens: _nonNegativeInt(raw['total_tokens']),
        analysisCount: _nonNegativeInt(raw['analysis_count']),
        estimatedAnalysisCount: _nonNegativeInt(
          raw['estimated_analysis_count'],
        ),
        partialAnalysisCount: _nonNegativeInt(raw['partial_analysis_count']),
        updatedAtMs: _nonNegativeInt(raw['updated_at_ms']),
      );
    } catch (_) {
      return ByokTokenUsageTotals.empty;
    }
  }

  Future<AiProvider?> resolveProvider() =>
      resolveProviderWithContract(SessionAiContract.forCurrentSession);

  Future<AiProvider?> resolveProviderWithContract(
    AiContract? Function() resolveContract,
  ) async {
    final mode = await getMode();
    switch (mode) {
      case AiMode.off:
        return null;
      case AiMode.platform:
        final token = await PlatformAuthStore.instance.userToken();
        if (token == null || token.isEmpty) return null;
        return PlatformAiProvider(token: token);
      case AiMode.byok:
        final key = await getByokKey();
        if (key == null || key.isEmpty) return null;
        try {
          return ByokAiProvider(apiKey: key, contract: resolveContract());
        } catch (_) {
          // Native lib older than Dart contract surface — UI shows update hint.
          return null;
        }
    }
  }
}

int _nonNegativeInt(Object? value) {
  final parsed = value is num ? value.toInt() : int.tryParse('$value') ?? 0;
  return parsed < 0 ? 0 : parsed;
}
