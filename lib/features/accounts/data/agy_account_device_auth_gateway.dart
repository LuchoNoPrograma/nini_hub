import 'package:nini_hub/features/accounts/domain/account_device_auth.dart';
import 'package:nini_hub/features/accounts/domain/account_failure.dart';
import 'package:nini_hub/features/profiles/domain/profile.dart';
import 'package:nini_hub/providers/antigravity/agy_auth_login_client.dart';

typedef AgyAccountAuthStarter =
    Future<AccountAuthorizationCodeSession> Function(Profile profile);

final class AgyAccountDeviceAuthGateway implements AccountDeviceAuthGateway {
  AgyAccountDeviceAuthGateway(AgyAuthLoginClient client)
    : _start = ((profile) async =>
          _AgyAccountAuthSession(await client.start(profile)));

  AgyAccountDeviceAuthGateway.withStarter(this._start);

  final AgyAccountAuthStarter _start;

  @override
  Future<AccountDeviceAuthSession> start(
    Profile profile, {
    AccountAuthMethod method = AccountAuthMethod.deviceCode,
  }) => _translated(() => _start(profile));
}

Future<T> _translated<T>(Future<T> Function() action) async {
  try {
    return await action();
  } on AgyAuthLoginFailure catch (failure) {
    throw AccountAuthProviderFailure(
      failure.message,
      code: failure.code,
      actionUrl: failure.actionUrl,
    );
  }
}

final class _AgyAccountAuthSession implements AccountAuthorizationCodeSession {
  const _AgyAccountAuthSession(this.session);

  final AgyAuthLoginSession session;

  @override
  String get verificationUrl => session.verificationUrl;

  @override
  String get userCode => '';

  @override
  bool get opensBrowserItself => false;

  @override
  Future<void> submitAuthorizationCode(String code) =>
      _translated(() => session.submitCode(code));

  @override
  Future<bool> waitForCompletion() => _translated(session.waitForCompletion);

  @override
  Future<void> cancel() => session.cancel();

  @override
  Future<void> close() => session.close();
}
