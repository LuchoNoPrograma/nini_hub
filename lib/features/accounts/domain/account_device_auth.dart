import 'package:nini_hub/features/profiles/domain/profile.dart';

enum AccountAuthMethod { browser, deviceCode }

abstract interface class AccountDeviceAuthSession {
  String get verificationUrl;

  String get userCode;

  Future<bool> waitForCompletion();

  Future<void> cancel();

  Future<void> close();
}

/// A session whose provider accepts an authorization code pasted back into the
/// app (either as a fallback after opening the browser itself, or as the
/// primary handoff when Nini Hub opens [verificationUrl]).
abstract interface class AccountAuthorizationCodeSession
    implements AccountDeviceAuthSession {
  /// Whether the provider CLI already opens the sign-in URL in the browser.
  bool get opensBrowserItself;

  Future<void> submitAuthorizationCode(String code);
}

abstract interface class AccountDeviceAuthGateway {
  Future<AccountDeviceAuthSession> start(
    Profile profile, {
    AccountAuthMethod method = AccountAuthMethod.deviceCode,
  });
}

abstract interface class AccountDeviceAuthActivityRecorder {
  Future<void> recordStarted(Profile profile);

  Future<void> recordCompleted(Profile profile, {required bool success});
}

abstract interface class AccountAuthenticationStore {
  Future<void> markAuthenticated(String profileId);
}
