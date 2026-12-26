enum AccountUpdateProgress { displaySaved, detailsSaved }

enum AccountDeviceAuthProgress {
  startRecorded,
  completionRecorded,
  authenticationPersisted,
  profilesSynchronized,
  usageRefreshed,
}

/// The provider CLI rejected or could not finish the sign-in. [message] is
/// already user-facing and free of credentials or links.
final class AccountAuthProviderFailure implements Exception {
  const AccountAuthProviderFailure(this.message, {this.code, this.actionUrl});

  final String message;
  final String? code;

  /// Provider page the user must visit to resolve the failure.
  final String? actionUrl;

  @override
  String toString() => message;
}

final class AccountNotFoundFailure implements Exception {
  const AccountNotFoundFailure(this.profileId);

  final String profileId;

  @override
  String toString() => 'Account not found: $profileId';
}

final class AccountUpdateResultNotFoundFailure implements Exception {
  const AccountUpdateResultNotFoundFailure(this.profileId);

  final String profileId;

  @override
  String toString() => 'Updated account not found: $profileId';
}

final class AccountUpdateAppliedFailure implements Exception {
  const AccountUpdateAppliedFailure({
    required this.profileId,
    required this.progress,
    required this.cause,
  });

  final String profileId;
  final AccountUpdateProgress progress;
  final Object cause;

  @override
  String toString() =>
      'Account update partially applied for $profileId '
      'through ${progress.name}: $cause';
}

final class AccountDeviceAuthAppliedFailure implements Exception {
  const AccountDeviceAuthAppliedFailure({
    required this.profileId,
    required this.progress,
    required this.cause,
  });

  final String profileId;
  final AccountDeviceAuthProgress progress;
  final Object cause;

  @override
  String toString() => cause.toString();
}
