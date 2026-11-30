import 'package:flutter/widgets.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../features/ai_coverage/domain/coverage_job_state.dart';

AppLocalizations coverageNotifyLocalizations() {
  final locale = WidgetsBinding.instance.platformDispatcher.locale;
  return lookupAppLocalizations(locale);
}

({String title, String body}) coverageCompleteNotification(
  AppLocalizations l10n,
  CoverageJobState state,
) {
  final remaining =
      state.reconciliationPending ??
      (state.totalUnclassified - state.analyzedFiles).clamp(
        0,
        state.totalUnclassified,
      );
  return (
    title: l10n.aiCoverageNotifyTitle,
    body: remaining == 0
        ? l10n.aiCoverageNotifyComplete(state.analyzedFiles)
        : l10n.aiCoverageNotifyPartial(remaining, state.totalUnclassified),
  );
}

({String title, String body}) coverageBudgetPausedNotification(
  AppLocalizations l10n,
  CoverageJobState state,
) {
  final body = state.budgetCredits > 0
      ? l10n.aiCoverageNotifyBudgetPausedCredits(
          state.usedCredits,
          state.budgetCredits,
        )
      : l10n.aiCoverageNotifyBudgetPausedTokens(
          state.usedTokens,
          state.budgetTokens,
        );
  return (title: l10n.aiCoverageNotifyTitle, body: body);
}

({String title, String body}) coverageFailedNotification(
  AppLocalizations l10n,
) => (title: l10n.aiCoverageNotifyTitle, body: l10n.aiCoverageNotifyFailed);
