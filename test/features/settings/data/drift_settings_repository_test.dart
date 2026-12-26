import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nini_hub/core/database/app_database.dart';
import 'package:nini_hub/features/settings/data/drift_settings_repository.dart';
import 'package:nini_hub/features/settings/domain/app_preferences.dart';

void main() {
  late AppDatabase database;
  late DriftSettingsRepository repository;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    repository = DriftSettingsRepository(database);
  });

  tearDown(() => database.close());

  test('schedule survives a save and reload without changing schema', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = DriftSettingsRepository(db);
    await db.saveSetting(
      'heartbeat_schedule',
      '{"version":1,"minutes":[450,1020],"weekdays":[1,3,5],"intervalMinutes":null}',
    );
    final loaded = await repo.load();
    await repo.save(loaded);
    final restored = await repo.load();
    expect(restored.heartbeatSchedule.slots, [450, 1020]);
    expect(restored.heartbeatSchedule.weekdays, [1, 3, 5]);
    expect(db.schemaVersion, 2);
    await db.saveSetting(
      'heartbeat_schedule',
      '{"version":1,"minutes":[],"weekdays":[]}',
    );
    expect((await repo.load()).heartbeatSchedule.slots, [0, 420, 720, 1020]);
  });

  test('loads legacy defaults when settings are absent', () async {
    final preferences = await repository.load();

    expect(preferences.theme, AppPreferences.defaults.theme);
    expect(preferences.accent, AppPreferences.defaults.accent);
    expect(preferences.fontScale, AppPreferences.defaults.fontScale);
    expect(preferences.fontFamily, AppPreferences.defaults.fontFamily);
    expect(preferences.concurrency, AppPreferences.defaults.concurrency);
    expect(preferences.timeoutSeconds, AppPreferences.defaults.timeoutSeconds);
    expect(preferences.compactCards, AppPreferences.defaults.compactCards);
    expect(
      preferences.weeklyKeepAliveEnabled,
      AppPreferences.defaults.weeklyKeepAliveEnabled,
    );
    expect(
      preferences.keepTerminalOpenAfterExit,
      AppPreferences.defaults.keepTerminalOpenAfterExit,
    );
    expect(preferences.spendExpiringResets, isTrue);
    expect(preferences.profilesRoot, AppPreferences.defaults.profilesRoot);
  });

  test('loads all persisted values with legacy parsing rules', () async {
    for (final entry in const {
      'theme': 'system',
      'accent': 'mint',
      'font_scale': '1.1',
      'font_family': 'ubuntu',
      'concurrency': '5',
      'timeout_seconds': '45',
      'compact_cards': 'true',
      'weekly_keep_alive_enabled': 'false',
      'keep_terminal_open_after_exit': 'false',
      'profiles_root_path': '/configured/profiles',
    }.entries) {
      await database.saveSetting(entry.key, entry.value);
    }

    final preferences = await repository.load();

    expect(preferences.theme, 'system');
    expect(preferences.accent, 'mint');
    expect(preferences.fontScale, 1.1);
    expect(preferences.fontFamily, 'ubuntu');
    expect(preferences.concurrency, 5);
    expect(preferences.timeoutSeconds, 45);
    expect(preferences.compactCards, isTrue);
    expect(preferences.weeklyKeepAliveEnabled, isFalse);
    expect(preferences.keepTerminalOpenAfterExit, isFalse);
    expect(preferences.profilesRoot, '/configured/profiles');
  });

  test('preserves legacy fallbacks and load-time range behavior', () async {
    for (final entry in const {
      'font_scale': '9',
      'concurrency': '99',
      'timeout_seconds': '1',
      'compact_cards': 'TRUE',
      'weekly_keep_alive_enabled': 'FALSE',
      'keep_terminal_open_after_exit': 'FALSE',
    }.entries) {
      await database.saveSetting(entry.key, entry.value);
    }

    final outsideRange = await repository.load();

    expect(outsideRange.fontScale, 1.2);
    expect(outsideRange.concurrency, 99);
    expect(outsideRange.timeoutSeconds, 1);
    expect(outsideRange.compactCards, isFalse);
    expect(outsideRange.weeklyKeepAliveEnabled, isTrue);
    expect(outsideRange.keepTerminalOpenAfterExit, isTrue);

    await database.saveSetting('font_scale', 'invalid');
    await database.saveSetting('concurrency', 'invalid');
    await database.saveSetting('timeout_seconds', 'invalid');

    final invalid = await repository.load();

    expect(invalid.fontScale, AppPreferences.defaults.fontScale);
    expect(invalid.concurrency, AppPreferences.defaults.concurrency);
    expect(invalid.timeoutSeconds, AppPreferences.defaults.timeoutSeconds);
  });

  test('saves every settings key with current timestamps', () async {
    const preferences = AppPreferences(
      theme: 'light',
      accent: 'amber',
      fontScale: 1.2,
      fontFamily: 'noto',
      concurrency: 6,
      timeoutSeconds: 5,
      compactCards: true,
      weeklyKeepAliveEnabled: false,
      keepTerminalOpenAfterExit: false,
      spendExpiringResets: false,
      profilesRoot: '/new/profiles',
    );

    await repository.save(preferences);

    expect(await database.setting('spend_expiring_resets'), 'false');
    expect((await repository.load()).spendExpiringResets, isFalse);
    expect(await database.setting('theme'), 'light');
    expect(await database.setting('accent'), 'amber');
    expect(await database.setting('font_scale'), '1.2');
    expect(await database.setting('font_family'), 'noto');
    expect(await database.setting('concurrency'), '6');
    expect(await database.setting('timeout_seconds'), '5');
    expect(await database.setting('compact_cards'), 'true');
    expect(await database.setting('weekly_keep_alive_enabled'), 'false');
    expect(await database.setting('keep_terminal_open_after_exit'), 'false');
    expect(await database.setting('profiles_root_path'), '/new/profiles');

    final rows = await database.select(database.appSettings).get();
    expect(rows, hasLength(12));
    final now = DateTime.now();
    expect(
      rows.every(
        (row) => now.difference(row.updatedAt).abs() < const Duration(days: 1),
      ),
      isTrue,
    );
  });
}
