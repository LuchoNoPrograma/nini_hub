import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nini_hub/core/database/app_database.dart';
import 'package:nini_hub/core/process/process_runner.dart';
import 'package:nini_hub/features/accounts/data/codex_account_device_auth_gateway.dart';
import 'package:nini_hub/features/accounts/data/process_account_device_auth_activity_recorder.dart';
import 'package:nini_hub/features/accounts/domain/account_device_auth.dart';
import 'package:nini_hub/features/profiles/domain/profile.dart';

void main() {
  test(
    'gateway forwards the complete profile to the configured starter',
    () async {
      Profile? received;
      AccountAuthMethod? receivedMethod;
      final session = _FakeSession();
      final gateway = CodexAccountDeviceAuthGateway.withStarter((
        profile, {
        AccountAuthMethod method = AccountAuthMethod.deviceCode,
      }) async {
        received = profile;
        receivedMethod = method;
        return session;
      });

      expect(await gateway.start(_profile()), same(session));
      expect(received?.id, 'account');
      expect(received?.profileHome, '/profiles/account');
      expect(receivedMethod, AccountAuthMethod.deviceCode);
      expect(
        await gateway.start(_profile(), method: AccountAuthMethod.browser),
        same(session),
      );
      expect(receivedMethod, AccountAuthMethod.browser);
    },
  );

  test(
    'activity recorder preserves Device Auth log fields and order',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final recorder = ProcessAccountDeviceAuthActivityRecorder(
        ProcessRunner(database),
      );

      await recorder.recordStarted(_profile());
      await recorder.recordCompleted(_profile(), success: true);
      await recorder.recordCompleted(_profile(), success: false);

      final logs = await database.select(database.commandLogs).get();
      expect(logs.map((log) => log.command), [
        'codex app-server account/login/start',
        'codex app-server account/login/completed',
        'codex app-server account/login/completed',
      ]);
      expect(logs.map((log) => log.status), ['success', 'success', 'error']);
      expect(logs.first.summary, 'Vincular Account');
      expect(logs.first.profileId, 'account');
      expect(logs.last.output, 'El acceso no fue confirmado.');
    },
  );

  test(
    'activity recorder logs Antigravity CLI login commands and product name',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final recorder = ProcessAccountDeviceAuthActivityRecorder(
        ProcessRunner(database),
      );
      const agyProfile = Profile(
        id: 'agy-luis',
        toolKey: 'agy-cli',
        profileName: 'luis',
        commandName: 'agy-luis',
        displayName: 'Luis',
        profileHome: '/profiles/agy-cli/luis',
        source: ProfileSource.multiCli,
        kind: ProfileKind.full,
        hasAuthFile: false,
        isAvailable: true,
        isFavorite: false,
      );

      await recorder.recordStarted(agyProfile);
      await recorder.recordCompleted(agyProfile, success: true);

      final logs = await database.select(database.commandLogs).get();
      expect(logs.map((log) => log.command), [
        'nini-agents exec agy-cli/luis -- acp --login',
        'nini-agents exec agy-cli/luis -- acp --login',
      ]);
      expect(
        logs.first.output,
        'Antigravity CLI inició el flujo oficial de acceso.',
      );
      expect(
        logs.last.output,
        'Antigravity CLI confirmó la cuenta y guardó la credencial en el perfil.',
      );
    },
  );
}

final class _FakeSession implements AccountDeviceAuthSession {
  @override
  String get userCode => 'ABCD-EFGH';

  @override
  String get verificationUrl => 'https://example.com/device';

  @override
  Future<void> cancel() async {}

  @override
  Future<void> close() async {}

  @override
  Future<bool> waitForCompletion() async => true;
}

Profile _profile() => const Profile(
  id: 'account',
  toolKey: 'codex',
  profileName: 'account',
  commandName: 'codex-account',
  displayName: 'Account',
  profileHome: '/profiles/account',
  source: ProfileSource.multiCli,
  kind: ProfileKind.full,
  hasAuthFile: false,
  isAvailable: true,
  isFavorite: false,
);
