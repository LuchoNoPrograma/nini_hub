import 'package:nini_hub/core/process/process_runner.dart';
import 'package:nini_hub/features/accounts/domain/account_device_auth.dart';
import 'package:nini_hub/features/profiles/domain/profile.dart';
import 'package:nini_hub/features/profiles/domain/profile_provider.dart';

final class ProcessAccountDeviceAuthActivityRecorder
    implements AccountDeviceAuthActivityRecorder {
  const ProcessAccountDeviceAuthActivityRecorder(this.runner);

  final ProcessRunner runner;

  @override
  Future<void> recordStarted(Profile profile) => runner.addInternalLog(
    summary: 'Vincular ${profile.displayName}',
    status: 'success',
    output: switch (profile.toolKey) {
      'claude-cli' => 'Claude Code inició el flujo oficial de acceso.',
      'agy-cli' => 'Antigravity CLI inició el flujo oficial de acceso.',
      _ => 'Codex inició el flujo oficial de código de dispositivo.',
    },
    profileId: profile.id,
    command: _startCommand(profile),
  );

  @override
  Future<void> recordCompleted(
    Profile profile, {
    required bool success,
  }) => runner.addInternalLog(
    summary: 'Vincular ${profile.displayName}',
    status: success ? 'success' : 'error',
    output: success
        ? '${_productName(profile)} confirmó la cuenta y guardó la credencial en el perfil.'
        : 'El acceso no fue confirmado.',
    profileId: profile.id,
    command: switch (profile.toolKey) {
      'claude-cli' => 'nini-agents exec ${_spec(profile)} -- auth login',
      'agy-cli' => 'nini-agents exec ${_spec(profile)} -- acp --login',
      _ => 'codex app-server account/login/completed',
    },
  );

  static String _startCommand(Profile profile) => switch (profile.toolKey) {
    'claude-cli' => 'nini-agents exec ${_spec(profile)} -- auth login',
    'agy-cli' => 'nini-agents exec ${_spec(profile)} -- acp --login',
    _ => 'codex app-server account/login/start',
  };

  static String _productName(Profile profile) =>
      profileProviderOrNull(profile.toolKey)?.productName ?? 'Codex';

  static String _spec(Profile profile) =>
      profileProvider(profile.toolKey).profileSpec(profile.profileName);
}
