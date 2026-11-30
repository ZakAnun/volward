import 'dart:async';

import 'package:flutter/material.dart';

import 'infrastructure/ai/ai_settings_store.dart';
import 'features/ai_coverage/presentation/platform_auth_messages.dart';
import 'infrastructure/ai/platform_auth_store.dart';
import 'analytics/analytics.dart';
import 'analytics/analytics_events.dart';
import 'features/scan/scan_preferences.dart';
import 'l10n/generated/app_localizations.dart';
import 'l10n/l10n.dart';
import 'theme/apple_tokens.dart';
import 'theme/volward_theme_settings.dart';
import 'theme/volward_tokens.dart';
import 'updater/app_updater.dart';
import 'updater/update_error_message.dart';
import 'updater/update_models.dart';
import 'volward_session.dart';
import 'widgets/ai_purchase_dialog.dart';
import 'widgets/apple_widgets.dart';
import 'widgets/platform_link_email_section.dart';
import 'widgets/top_toast.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.themeSettings,
    required this.session,
    required this.deletableOnly,
    required this.onDeletableOnlyChanged,
    required this.updater,
  });

  final VolwardThemeSettings themeSettings;
  final VolwardSession session;
  final bool deletableOnly;
  final ValueChanged<bool> onDeletableOnlyChanged;
  final AppUpdater updater;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  ScanPreferences get _scanPreferences => widget.session;

  late bool _deletableOnly;
  final _apiKeyController = TextEditingController();
  final _coverageBudgetTokensController = TextEditingController();
  final _coverageBudgetCreditsController = TextEditingController();
  AiMode _aiMode = AiMode.off;
  bool _hasByokKey = false;
  PlatformUser? _platformUser;
  String? _platformBanner;
  bool _platformLoading = false;
  int _platformLoadGeneration = 0;
  bool _conclusionNarrativeEnabled = false;
  bool _conclusionNarrativeAuto = true;

  @override
  void initState() {
    super.initState();
    _deletableOnly = widget.deletableOnly;
    _loadAiSettings();
  }

  @override
  void dispose() {
    _apiKeyController.dispose();
    _coverageBudgetTokensController.dispose();
    _coverageBudgetCreditsController.dispose();
    super.dispose();
  }

  Future<void> _reloadCoverageBudgetFields() async {
    final budgets = await AiSettingsStore.instance.loadCoverageBudgetSettings();
    if (!mounted) return;
    setState(() {
      _coverageBudgetTokensController.text = '${budgets.tokens}';
      _coverageBudgetCreditsController.text = '${budgets.credits}';
    });
  }

  Future<void> _loadAiSettings() async {
    try {
      final store = AiSettingsStore.instance;
      final mode = await store.getMode();
      if (mounted) {
        setState(() {
          _aiMode = mode;
          _platformLoading = mode == AiMode.platform && _platformUser == null;
        });
      }
      if (mode == AiMode.platform && mounted) {
        unawaited(_refreshPlatformSession(context.l10n));
      }

      String? key;
      try {
        key = await store.getByokKey();
      } catch (_) {
        // Keychain / secure storage may be unavailable in widget tests.
        key = null;
      }
      if (!mounted) return;
      await _reloadCoverageBudgetFields();
      final narrativeEnabled = await store.conclusionNarrativeEnabled();
      final narrativeAuto = await store.conclusionNarrativeAuto();
      if (!mounted) return;
      setState(() {
        _hasByokKey = key != null && key.isNotEmpty;
        if (_hasByokKey) {
          _apiKeyController.text = '••••••••••••••••';
        }
        _conclusionNarrativeEnabled = narrativeEnabled;
        _conclusionNarrativeAuto = narrativeAuto;
      });
    } catch (_) {
      // Keep defaults when settings file / keychain is unavailable.
    }
  }

  Future<void> _refreshPlatformSession(AppLocalizations l10n) async {
    final generation = ++_platformLoadGeneration;
    if (_platformUser == null && mounted) {
      setState(() => _platformLoading = true);
    }
    PlatformUser? platformUser;
    String? banner;
    try {
      platformUser = await PlatformAuthStore.instance.restorePlatformUser();
      if (platformUser == null) {
        banner = null;
      }
    } catch (e) {
      platformUser = await PlatformAuthStore.instance.currentUser();
      banner = platformUser == null ? platformAuthErrorMessage(l10n, e) : null;
    }
    if (!mounted ||
        generation != _platformLoadGeneration ||
        _aiMode != AiMode.platform) {
      return;
    }
    setState(() {
      _platformUser = platformUser;
      _platformBanner = banner;
      _platformLoading = false;
    });
  }

  Future<void> _saveCoverageBudget({required bool tokens}) async {
    final l10n = context.l10n;
    final raw = tokens
        ? _coverageBudgetTokensController.text.trim()
        : _coverageBudgetCreditsController.text.trim();
    final parsed = int.tryParse(raw);
    if (parsed == null || parsed <= 0) {
      if (mounted) {
        showTopToast(context, message: l10n.aiSettingsCoverageBudgetInvalid);
      }
      return;
    }
    final store = AiSettingsStore.instance;
    if (tokens) {
      await store.setCoverageBudgetTokens(parsed);
    } else {
      await store.setCoverageBudgetCredits(parsed);
    }
    if (!mounted) return;
    await _reloadCoverageBudgetFields();
    if (!mounted) return;
    showTopToast(context, message: l10n.aiSettingsCoverageBudgetSaved);
  }

  Future<void> _openPurchase() async {
    final user = _platformUser;
    if (user == null) return;
    final before = user.credits;
    final bought = await showAiPurchaseDialog(context);
    if (!mounted) return;
    final refreshed = await PlatformAuthStore.instance.currentUser();
    if (!mounted) return;
    setState(() => _platformUser = refreshed ?? _platformUser);
    if (bought != null && refreshed != null && refreshed.credits > before) {
      unawaited(
        Analytics.instance.track(AnalyticsEvents.aiCreditsPurchased, {
          'pack_id': bought.packId,
          'credits': bought.credits,
        }),
      );
    }
  }

  Future<void> _saveApiKey() async {
    final l10n = context.l10n;
    final raw = _apiKeyController.text.trim();
    if (raw.isEmpty || raw.startsWith('•')) return;
    try {
      await AiSettingsStore.instance.setByokKey(raw);
      await AiSettingsStore.instance.setMode(AiMode.byok);
    } catch (e) {
      if (!mounted) return;
      showTopToast(
        context,
        message: '${l10n.aiErrorUnknown}: $e',
        type: ToastType.error,
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _aiMode = AiMode.byok;
      _hasByokKey = true;
      _apiKeyController.text = '••••••••••••••••';
    });
    showTopToast(
      context,
      message: l10n.aiSettingsApiKeySaved,
      type: ToastType.success,
    );
  }

  Future<void> _clearApiKey() async {
    final l10n = context.l10n;
    try {
      await AiSettingsStore.instance.clearByokKey();
    } catch (e) {
      if (!mounted) return;
      showTopToast(
        context,
        message: '${l10n.aiErrorUnknown}: $e',
        type: ToastType.error,
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _hasByokKey = false;
      _apiKeyController.clear();
    });
    showTopToast(
      context,
      message: l10n.aiSettingsApiKeyCleared,
      type: ToastType.success,
    );
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.deletableOnly != widget.deletableOnly) {
      _deletableOnly = widget.deletableOnly;
    }
  }

  Future<void> _checkForUpdates(BuildContext context) async {
    final l10n = context.l10n;
    await widget.updater.check(userInitiated: true);
    if (!context.mounted) return;
    final status = widget.updater.status;
    if (status.phase == UpdatePhase.upToDate) {
      showTopToast(
        context,
        message: l10n.settingsUpToDate,
        type: ToastType.success,
      );
      return;
    }
    if (status.phase == UpdatePhase.error) {
      showTopToast(
        context,
        message: formatUpdateStatusError(l10n, status),
        type: ToastType.error,
      );
    }
  }

  Future<void> _setAiMode(AiMode mode, AppLocalizations l10n) async {
    if (mode == _aiMode) return;

    final from = _aiMode;
    setState(() {
      _aiMode = mode;
      if (mode == AiMode.off) {
        _platformUser = null;
        _platformBanner = null;
        _platformLoading = false;
        ++_platformLoadGeneration;
      } else if (mode == AiMode.byok) {
        _platformLoading = false;
        ++_platformLoadGeneration;
        if (_hasByokKey && !_apiKeyController.text.startsWith('•')) {
          _apiKeyController.text = '••••••••••••••••';
        }
      } else if (mode == AiMode.platform) {
        _platformBanner = null;
        _platformLoading = _platformUser == null;
      }
    });

    unawaited(AiSettingsStore.instance.setMode(mode));
    unawaited(
      Analytics.instance.track(AnalyticsEvents.aiModeChanged, {
        'from': from.name,
        'to': mode.name,
      }),
    );

    if (mode == AiMode.platform) {
      unawaited(_refreshPlatformSession(l10n));
    }
    unawaited(_reloadCoverageBudgetFields());
  }

  @override
  Widget build(BuildContext context) {
    final v = context.volward;
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: v.canvasParchment,
      appBar: AppBar(
        title: Text(l10n.settingsTitle),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 18),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([widget.themeSettings, _scanPreferences]),
        builder: (context, _) {
          return ListView(
            padding: const EdgeInsets.fromLTRB(
              AppleSpacing.lg,
              AppleSpacing.sm,
              AppleSpacing.lg,
              AppleSpacing.xxl,
            ),
            children: [
              _SettingsSectionCard(
                tokens: v,
                icon: Icons.auto_awesome_outlined,
                title: l10n.aiSettingsTitle,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _AiModePicker(
                      value: _aiMode,
                      onChanged: (mode) => _setAiMode(mode, l10n),
                    ),
                    if (_aiMode == AiMode.platform) ...[
                      const SizedBox(height: AppleSpacing.md),
                      if (_platformBanner != null)
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: AppleSpacing.xs,
                          ),
                          child: Text(
                            _platformBanner!,
                            style: context.vwFinePrint.copyWith(
                              color: v.warning,
                            ),
                          ),
                        ),
                      if (_platformLoading && _platformUser == null)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: AppleSpacing.sm,
                          ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: v.primary,
                                ),
                              ),
                              const SizedBox(width: AppleSpacing.sm),
                              Expanded(
                                child: Text(
                                  l10n.aiSettingsPlatformLoading,
                                  style: context.vwCaption,
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        AnimatedCrossFade(
                          duration: const Duration(milliseconds: 200),
                          sizeCurve: Curves.easeInOut,
                          firstCurve: Curves.easeInOut,
                          secondCurve: Curves.easeInOut,
                          crossFadeState: _platformUser == null
                              ? CrossFadeState.showFirst
                              : CrossFadeState.showSecond,
                          firstChild: PlatformLinkEmailSection(
                            onLinked: (user) {
                              setState(() {
                                _platformUser = user;
                                _platformBanner = null;
                                _platformLoading = false;
                              });
                              showTopToast(
                                context,
                                message: l10n.aiSettingsLinkSuccess,
                              );
                            },
                            onError: (msg) =>
                                setState(() => _platformBanner = msg),
                          ),
                          secondChild: _platformUser == null
                              ? const SizedBox.shrink()
                              : Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Text(
                                      l10n.aiSettingsLinkedAs(
                                        _platformUser!.email,
                                      ),
                                      style: context.vwFinePrint,
                                    ),
                                    const SizedBox(height: AppleSpacing.xs),
                                    Text(
                                      l10n.aiSettingsCreditsRemaining(
                                        _platformUser!.credits,
                                      ),
                                      style: context.vwCaptionStrong,
                                    ),
                                    const SizedBox(height: AppleSpacing.xs),
                                    AppleButton(
                                      label: l10n.aiSettingsBuyCredits,
                                      variant: AppleButtonVariant.pearl,
                                      onPressed: _openPurchase,
                                    ),
                                  ],
                                ),
                        ),
                      const SizedBox(height: AppleSpacing.md),
                      Text(
                        l10n.aiSettingsCoverageBudgetCreditsLabel,
                        style: context.vwCaptionStrong,
                      ),
                      const SizedBox(height: AppleSpacing.xs),
                      Text(
                        l10n.aiSettingsCoverageBudgetCreditsDescription,
                        style: context.vwFinePrint.copyWith(
                          color: v.inkMuted48,
                        ),
                      ),
                      const SizedBox(height: AppleSpacing.xs),
                      TextField(
                        controller: _coverageBudgetCreditsController,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          hintText: l10n.aiSettingsCoverageBudgetCreditsHint,
                          isDense: true,
                          filled: true,
                          fillColor: v.surfacePearl,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(AppleRadius.sm),
                            borderSide: BorderSide(color: v.hairline),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(AppleRadius.sm),
                            borderSide: BorderSide(color: v.hairline),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppleSpacing.sm),
                      AppleButton(
                        label: l10n.aiSettingsCoverageBudgetSave,
                        variant: AppleButtonVariant.pearl,
                        onPressed: () =>
                            unawaited(_saveCoverageBudget(tokens: false)),
                      ),
                    ],
                    if (_aiMode == AiMode.byok) ...[
                      const SizedBox(height: AppleSpacing.md),
                      TextField(
                        controller: _apiKeyController,
                        obscureText: true,
                        decoration: InputDecoration(
                          hintText: l10n.aiSettingsApiKeyHint,
                          isDense: true,
                          filled: true,
                          fillColor: v.surfacePearl,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(AppleRadius.sm),
                            borderSide: BorderSide(color: v.hairline),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(AppleRadius.sm),
                            borderSide: BorderSide(color: v.hairline),
                          ),
                        ),
                        onTap: () {
                          if (_hasByokKey &&
                              _apiKeyController.text.startsWith('•')) {
                            _apiKeyController.clear();
                          }
                        },
                      ),
                      const SizedBox(height: AppleSpacing.sm),
                      Wrap(
                        spacing: AppleSpacing.sm,
                        runSpacing: AppleSpacing.sm,
                        children: [
                          AppleButton(
                            label: l10n.aiSettingsSaveKey,
                            variant: AppleButtonVariant.pearl,
                            onPressed: _saveApiKey,
                          ),
                          AppleButton(
                            label: l10n.aiSettingsClearKey,
                            variant: AppleButtonVariant.pearl,
                            onPressed:
                                _hasByokKey || _apiKeyController.text.isNotEmpty
                                ? _clearApiKey
                                : null,
                          ),
                        ],
                      ),
                      const SizedBox(height: AppleSpacing.md),
                      Text(
                        l10n.aiSettingsCoverageBudgetTokensLabel,
                        style: context.vwCaptionStrong,
                      ),
                      const SizedBox(height: AppleSpacing.xs),
                      Text(
                        l10n.aiSettingsCoverageBudgetTokensDescription,
                        style: context.vwFinePrint.copyWith(
                          color: v.inkMuted48,
                        ),
                      ),
                      const SizedBox(height: AppleSpacing.xs),
                      TextField(
                        controller: _coverageBudgetTokensController,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          hintText: l10n.aiSettingsCoverageBudgetTokensHint,
                          isDense: true,
                          filled: true,
                          fillColor: v.surfacePearl,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(AppleRadius.sm),
                            borderSide: BorderSide(color: v.hairline),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(AppleRadius.sm),
                            borderSide: BorderSide(color: v.hairline),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppleSpacing.sm),
                      AppleButton(
                        label: l10n.aiSettingsCoverageBudgetSave,
                        variant: AppleButtonVariant.pearl,
                        onPressed: () =>
                            unawaited(_saveCoverageBudget(tokens: true)),
                      ),
                    ],
                    const SizedBox(height: AppleSpacing.md),
                    _SettingsSwitch(
                      title: l10n.aiSettingsConclusionNarrativeEnabledTitle,
                      subtitle:
                          l10n.aiSettingsConclusionNarrativeEnabledDescription,
                      value: _conclusionNarrativeEnabled,
                      enabled: _aiMode != AiMode.off,
                      onChanged: (value) async {
                        setState(() => _conclusionNarrativeEnabled = value);
                        await AiSettingsStore.instance
                            .setConclusionNarrativeEnabled(value);
                      },
                    ),
                    const Divider(height: AppleSpacing.lg),
                    _SettingsSwitch(
                      title: l10n.aiSettingsConclusionNarrativeAutoTitle,
                      subtitle:
                          l10n.aiSettingsConclusionNarrativeAutoDescription,
                      value: _conclusionNarrativeAuto,
                      enabled:
                          _aiMode != AiMode.off && _conclusionNarrativeEnabled,
                      onChanged: (value) async {
                        setState(() => _conclusionNarrativeAuto = value);
                        await AiSettingsStore.instance
                            .setConclusionNarrativeAuto(value);
                      },
                    ),
                    const SizedBox(height: AppleSpacing.md),
                    Text(l10n.aiPrivacyTitle, style: context.vwCaptionStrong),
                    const SizedBox(height: AppleSpacing.xs),
                    Text(
                      l10n.aiPrivacyBody,
                      style: context.vwFinePrint.copyWith(color: v.inkMuted48),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppleSpacing.lg),
              _SettingsSectionCard(
                tokens: v,
                icon: Icons.palette_outlined,
                title: l10n.settingsAppearanceSection,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      l10n.settingsThemeTitle,
                      style: context.vwCaptionStrong,
                    ),
                    const SizedBox(height: AppleSpacing.xs),
                    _ThemeModePicker(
                      value: widget.themeSettings.preference,
                      onChanged: widget.themeSettings.setPreference,
                    ),
                    const Divider(height: AppleSpacing.lg),
                    Text(
                      l10n.settingsLanguageTitle,
                      style: context.vwCaptionStrong,
                    ),
                    const SizedBox(height: AppleSpacing.xs),
                    _LocaleModePicker(
                      value: widget.themeSettings.localePreference,
                      onChanged: widget.themeSettings.setLocalePreference,
                    ),
                    const Divider(height: AppleSpacing.lg),
                    Text(
                      l10n.settingsAccentColorTitle,
                      style: context.vwCaptionStrong,
                    ),
                    const SizedBox(height: AppleSpacing.xs),
                    Text(
                      l10n.settingsAccentColorDescription,
                      style: context.vwFinePrint,
                    ),
                    const SizedBox(height: AppleSpacing.sm),
                    Wrap(
                      spacing: AppleSpacing.sm,
                      runSpacing: AppleSpacing.sm,
                      children: [
                        for (final preset in VolwardTokens.accentPresets)
                          _AccentSwatch(
                            label: preset.$1,
                            color: preset.$2,
                            selected:
                                widget.themeSettings.accentColor.toARGB32() ==
                                preset.$2.toARGB32(),
                            onTap: () =>
                                widget.themeSettings.setAccentColor(preset.$2),
                          ),
                      ],
                    ),
                    const SizedBox(height: AppleSpacing.sm),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(AppleRadius.sm),
                        border: Border.all(color: v.hairline),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppleSpacing.sm,
                          vertical: AppleSpacing.xs,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 14,
                              height: 14,
                              decoration: BoxDecoration(
                                color: scheme.primary,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: AppleSpacing.xs),
                            Expanded(
                              child: Text(
                                l10n.settingsAccentPreview,
                                style: context.vwCaption,
                              ),
                            ),
                            Text(
                              l10n.settingsAccentPrimary,
                              style: context.vwFinePrint,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppleSpacing.lg),
              _SettingsSectionCard(
                tokens: v,
                icon: Icons.view_agenda_outlined,
                title: l10n.settingsScanResultsSection,
                child: Column(
                  children: [
                    _SettingsSwitch(
                      title: l10n.settingsDeletableOnlyTitle,
                      subtitle: l10n.settingsDeletableOnlyDescription,
                      value: _deletableOnly,
                      enabled: !_scanPreferences.scanning,
                      onChanged: (value) {
                        setState(() => _deletableOnly = value);
                        widget.onDeletableOnlyChanged(value);
                      },
                    ),
                    const Divider(height: AppleSpacing.lg),
                    _SettingsSwitch(
                      title: l10n.settingsIncrementalScanTitle,
                      subtitle: _scanPreferences.canUseIncrementalScan
                          ? l10n.settingsIncrementalScanDescription
                          : l10n.settingsIncrementalScanUnsupported,
                      value: _scanPreferences.incrementalScan,
                      enabled:
                          !_scanPreferences.scanning &&
                          _scanPreferences.canUseIncrementalScan,
                      onChanged: _scanPreferences.setIncrementalScan,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppleSpacing.lg),
              _SettingsSectionCard(
                tokens: v,
                icon: Icons.upgrade_outlined,
                title: l10n.settingsAboutSection,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _SettingsSwitch(
                      title: l10n.settingsAutoDownloadUpdatesTitle,
                      subtitle: l10n.settingsAutoDownloadUpdatesDescription,
                      value: widget.themeSettings.autoDownloadUpdates,
                      enabled: true,
                      onChanged: widget.themeSettings.setAutoDownloadUpdates,
                    ),
                    const Divider(height: AppleSpacing.lg),
                    ListenableBuilder(
                      listenable: widget.updater,
                      builder: (context, _) {
                        final status = widget.updater.status;
                        return FutureBuilder<String>(
                          future: widget.updater.localVersion(),
                          builder: (context, snap) {
                            final version = snap.data ?? '…';
                            final percent = ((status.progress ?? 0) * 100)
                                .round();
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  l10n.settingsCurrentVersion(version),
                                  style: context.vwCaptionStrong,
                                ),
                                const SizedBox(height: AppleSpacing.sm),
                                if (status.phase == UpdatePhase.checking)
                                  Text(
                                    l10n.settingsCheckingForUpdates,
                                    style: context.vwFinePrint,
                                  )
                                else if (status.phase == UpdatePhase.upToDate)
                                  Text(
                                    l10n.settingsUpToDate,
                                    style: context.vwFinePrint,
                                  )
                                else if (status.phase == UpdatePhase.available)
                                  Text(
                                    l10n.settingsUpdateAvailable(
                                      status.release!.version,
                                    ),
                                    style: context.vwFinePrint,
                                  )
                                else if (status.phase ==
                                    UpdatePhase.downloading)
                                  Text(
                                    l10n.settingsDownloadingUpdate(percent),
                                    style: context.vwFinePrint,
                                  )
                                else if (status.phase == UpdatePhase.installing)
                                  Text(
                                    l10n.settingsInstallingUpdate,
                                    style: context.vwFinePrint,
                                  )
                                else if (status.phase ==
                                    UpdatePhase.readyToInstall)
                                  Text(
                                    l10n.settingsUpdateReady,
                                    style: context.vwFinePrint,
                                  )
                                else if (status.phase == UpdatePhase.error)
                                  Text(
                                    formatUpdateStatusError(l10n, status),
                                    style: context.vwFinePrint,
                                  ),
                                const SizedBox(height: AppleSpacing.sm),
                                Wrap(
                                  spacing: AppleSpacing.sm,
                                  runSpacing: AppleSpacing.sm,
                                  children: [
                                    // A prefetched package is waiting. Show both the
                                    // install button and a re-check button so a newer
                                    // release published after the prefetch can still be
                                    // discovered and supersede the parked download.
                                    if (status.phase ==
                                        UpdatePhase.readyToInstall)
                                      AppleButton(
                                        label: l10n.updateReadyAction,
                                        onPressed: () => unawaited(
                                          widget.updater.installDownloaded(),
                                        ),
                                      ),
                                    if (status.phase != UpdatePhase.checking &&
                                        status.phase !=
                                            UpdatePhase.downloading &&
                                        status.phase != UpdatePhase.installing)
                                      AppleButton(
                                        label: l10n.settingsCheckForUpdates,
                                        variant: AppleButtonVariant.pearl,
                                        onPressed: () =>
                                            _checkForUpdates(context),
                                      ),
                                    if (status.phase == UpdatePhase.available)
                                      AppleButton(
                                        label: l10n.settingsUpdateNow,
                                        onPressed: () =>
                                            widget.updater.downloadAndInstall(),
                                      ),
                                    if (status.phase == UpdatePhase.error ||
                                        status.failureKind ==
                                            UpdateFailureKind.noMatchingAsset ||
                                        status.failureKind ==
                                            UpdateFailureKind.integrity ||
                                        status.failureKind ==
                                            UpdateFailureKind
                                                .unsupportedRuntime)
                                      AppleButton(
                                        label: l10n.settingsOpenDownloadPage,
                                        variant: AppleButtonVariant.pearl,
                                        onPressed: () =>
                                            widget.updater.openDownloadPage(),
                                      ),
                                  ],
                                ),
                                if (status.phase ==
                                    UpdatePhase.downloading) ...[
                                  const SizedBox(height: AppleSpacing.sm),
                                  LinearProgressIndicator(
                                    value: status.progress,
                                  ),
                                ],
                              ],
                            );
                          },
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SettingsSwitch extends StatelessWidget {
  const _SettingsSwitch({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final v = context.volward;
    return Opacity(
      opacity: enabled ? 1 : 0.55,
      // RepaintBoundary prevents the disabled-state alpha layer from
      // re-rasterizing the text at reduced fidelity on Intel GPUs.
      child: RepaintBoundary(
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: context.vwCaptionStrong),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: context.vwFinePrint.copyWith(color: v.inkMuted48),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppleSpacing.md),
            Switch.adaptive(
              value: value,
              onChanged: enabled ? onChanged : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsSectionCard extends StatelessWidget {
  const _SettingsSectionCard({
    required this.tokens,
    required this.icon,
    required this.title,
    required this.child,
  });

  final VolwardTokens tokens;
  final IconData icon;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.canvas,
        borderRadius: BorderRadius.circular(AppleRadius.lg),
        border: Border.all(color: tokens.hairline),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppleSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: tokens.surfacePearl,
                    borderRadius: BorderRadius.circular(AppleRadius.sm),
                    border: Border.all(color: tokens.hairline),
                  ),
                  child: Icon(icon, size: 16, color: tokens.inkMuted80),
                ),
                const SizedBox(width: AppleSpacing.sm),
                Expanded(child: Text(title, style: context.vwCaptionStrong)),
              ],
            ),
            const SizedBox(height: AppleSpacing.md),
            child,
          ],
        ),
      ),
    );
  }
}

class _AiModePicker extends StatelessWidget {
  const _AiModePicker({required this.value, required this.onChanged});

  final AiMode value;
  final ValueChanged<AiMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final v = context.volward;
    final l10n = context.l10n;
    final options = [
      (AiMode.off, l10n.aiSettingsOffLabel, Icons.do_not_disturb_on_outlined),
      (AiMode.byok, l10n.aiSettingsByokLabel, Icons.key_outlined),
      // Volward 平台入口暂时隐藏；恢复时取消下行注释。
      // (AiMode.platform, l10n.aiSettingsPlatformLabel, Icons.cloud_outlined),
    ];

    return DecoratedBox(
      decoration: BoxDecoration(
        color: v.surfacePearl,
        borderRadius: BorderRadius.circular(AppleRadius.sm),
        border: Border.all(color: v.hairline),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppleRadius.sm),
        child: SizedBox(
          height: _settingsSegmentBarHeight,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < options.length; i++) ...[
                if (i > 0) Container(width: 1, color: v.hairline),
                Expanded(
                  child: _ThemeModeSegment(
                    label: options[i].$2,
                    icon: options[i].$3,
                    selected: value == options[i].$1,
                    isFirst: i == 0,
                    isLast: i == options.length - 1,
                    onTap: () => onChanged(options[i].$1),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact segmented bar (AI mode, theme, language).
const _settingsSegmentBarHeight = 40.0;

BorderRadius _settingsSegmentHighlightRadius({
  required bool selected,
  required bool isFirst,
  required bool isLast,
}) {
  if (!selected) return BorderRadius.zero;
  const radius = Radius.circular(AppleRadius.sm);
  if (isFirst && isLast) return const BorderRadius.all(radius);
  if (isFirst) {
    return const BorderRadius.only(topLeft: radius, bottomLeft: radius);
  }
  if (isLast) {
    return const BorderRadius.only(topRight: radius, bottomRight: radius);
  }
  return BorderRadius.zero;
}

class _ThemeModePicker extends StatelessWidget {
  const _ThemeModePicker({required this.value, required this.onChanged});

  final VolwardThemePreference value;
  final ValueChanged<VolwardThemePreference> onChanged;

  @override
  Widget build(BuildContext context) {
    final v = context.volward;
    final l10n = context.l10n;
    final segments = [
      (
        VolwardThemePreference.system,
        l10n.settingsThemeSystem,
        Icons.brightness_auto_outlined,
      ),
      (
        VolwardThemePreference.light,
        l10n.settingsThemeLight,
        Icons.light_mode_outlined,
      ),
      (
        VolwardThemePreference.dark,
        l10n.settingsThemeDark,
        Icons.dark_mode_outlined,
      ),
    ];

    return DecoratedBox(
      decoration: BoxDecoration(
        color: v.surfacePearl,
        borderRadius: BorderRadius.circular(AppleRadius.sm),
        border: Border.all(color: v.hairline),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppleRadius.sm),
        child: SizedBox(
          height: _settingsSegmentBarHeight,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < segments.length; i++) ...[
                if (i > 0) Container(width: 1, color: v.hairline),
                Expanded(
                  child: _ThemeModeSegment(
                    label: segments[i].$2,
                    icon: segments[i].$3,
                    selected: value == segments[i].$1,
                    isFirst: i == 0,
                    isLast: i == segments.length - 1,
                    onTap: () => onChanged(segments[i].$1),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _LocaleModePicker extends StatelessWidget {
  const _LocaleModePicker({required this.value, required this.onChanged});

  final VolwardLocalePreference value;
  final ValueChanged<VolwardLocalePreference> onChanged;

  @override
  Widget build(BuildContext context) {
    final v = context.volward;
    final l10n = context.l10n;
    final segments = [
      (
        VolwardLocalePreference.system,
        l10n.settingsLanguageSystem,
        Icons.language_outlined,
      ),
      (
        VolwardLocalePreference.zh,
        l10n.settingsLanguageChinese,
        Icons.translate_outlined,
      ),
      (
        VolwardLocalePreference.en,
        l10n.settingsLanguageEnglish,
        Icons.translate_outlined,
      ),
    ];

    return DecoratedBox(
      decoration: BoxDecoration(
        color: v.surfacePearl,
        borderRadius: BorderRadius.circular(AppleRadius.sm),
        border: Border.all(color: v.hairline),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppleRadius.sm),
        child: SizedBox(
          height: _settingsSegmentBarHeight,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < segments.length; i++) ...[
                if (i > 0) Container(width: 1, color: v.hairline),
                Expanded(
                  child: _ThemeModeSegment(
                    label: segments[i].$2,
                    icon: segments[i].$3,
                    selected: value == segments[i].$1,
                    isFirst: i == 0,
                    isLast: i == segments.length - 1,
                    onTap: () => onChanged(segments[i].$1),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemeModeSegment extends StatelessWidget {
  const _ThemeModeSegment({
    required this.label,
    required this.icon,
    required this.selected,
    required this.isFirst,
    required this.isLast,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool isFirst;
  final bool isLast;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final v = context.volward;
    final scheme = Theme.of(context).colorScheme;
    final bg = selected ? scheme.primary : Colors.transparent;
    final fg = selected ? scheme.onPrimary : v.inkMuted80;
    final highlightRadius = _settingsSegmentHighlightRadius(
      selected: selected,
      isFirst: isFirst,
      isLast: isLast,
    );

    return Material(
      color: bg,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: highlightRadius),
      child: InkWell(
        onTap: onTap,
        splashColor: Colors.transparent,
        highlightColor: v.dividerSoft,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppleSpacing.xs),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: context.vwFinePrint.copyWith(
                    color: fg,
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final v = context.volward;
    return Semantics(
      button: true,
      label: label,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppleRadius.pill),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? v.ink : v.hairline,
              width: selected ? 2.5 : 1,
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: color.withValues(alpha: 0.35),
                      blurRadius: 8,
                      spreadRadius: 1,
                    ),
                  ]
                : null,
          ),
          child: selected
              ? const Icon(Icons.check, size: 16, color: Colors.white)
              : null,
        ),
      ),
    );
  }
}
