import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:volward/ai/ai_settings_store.dart';
import 'package:volward/theme/volward_theme_settings.dart';
import 'package:volward/linux_desktop_integration.dart';
import 'package:volward/settings/settings_repository.dart';

void main() {
  test(
    'AI reads retain defaults for corrupt preferences without rewriting',
    () async {
      final dir = await Directory.systemTemp.createTemp('corrupt-defaults');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/settings.json');
      await file.writeAsString('broken');
      final ai = AiSettingsStore.instance..settingsFileForTest = file;
      addTearDown(() => ai.settingsFileForTest = null);
      expect(await ai.getMode(), AiMode.off);
      expect(await file.readAsString(), 'broken');
    },
  );

  test('real AI theme and desktop writers retain concurrent changes', () async {
    final dir = await Directory.systemTemp.createTemp('owners');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/settings.json');
    await file.writeAsString('{"unknown":42}');
    final icon = File('${dir.path}/icon.png');
    await icon.writeAsBytes([1, 2, 3]);
    final ai = AiSettingsStore.instance;
    ai.settingsFileForTest = file;
    addTearDown(() {
      ai.settingsFileForTest = null;
    });
    final theme = VolwardThemeSettings()..settingsFileForTest = file;
    addTearDown(theme.dispose);
    await Future.wait([
      theme.setPreference(VolwardThemePreference.dark),
      ai.setMode(AiMode.byok),
      ai.setByokProvider('test-provider'),
      ai.setConclusionNarrativeEnabled(true),
      installLinuxDesktopIntegration(
        paths: LinuxDesktopPaths(
          home: dir,
          execPath: '/test/volward',
          iconPng: icon,
        ),
        settingsFile: file,
        writeDesktopShortcut: false,
      ),
    ]);
    final map = jsonDecode(await file.readAsString()) as Map;
    expect(map['unknown'], 42);
    expect(map['theme_preference'], VolwardThemePreference.dark.index);
    expect(map['ai_mode'], 'byok');
    expect(map['ai_byok_provider'], 'test-provider');
    expect(map['ai_conclusion_narrative_enabled'], true);
    expect(map['linux_desktop_exec'], '/test/volward');
  });
  test('concurrent owners preserve all patches and unknown fields', () async {
    final dir = await Directory.systemTemp.createTemp('settings');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/settings.json');
    await file.writeAsString('{"unknown":{"nested":true}}');
    await Future.wait(
      List.generate(
        40,
        (i) => SettingsRepository(file).update((map) {
          map['key$i'] = i;
        }),
      ),
    );
    final map = jsonDecode(await file.readAsString()) as Map;
    expect(map.length, 41);
    expect(map['unknown'], {'nested': true});
  });
  test(
    'corrupt document is preserved and failure does not poison queue',
    () async {
      final dir = await Directory.systemTemp.createTemp('settings');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/settings.json');
      for (final original in ['broken', '[]']) {
        await file.writeAsString(original);
        await expectLater(
          SettingsRepository(file).update((m) {
            m['x'] = 1;
          }),
          throwsFormatException,
        );
        expect(await file.readAsString(), original);
      }
      await file.writeAsString('{}');
      await SettingsRepository(file).update((m) {
        m['ok'] = true;
      });
      expect((await SettingsRepository(file).read())['ok'], true);
    },
  );
}
