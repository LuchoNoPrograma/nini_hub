import 'package:nini_hub/features/usage/domain/usage.dart';

/// Decides when a quota reset that is about to expire should be spent.
abstract final class ExpiringResetCreditPolicy {
  /// Leaves room to retry before the provider drops the credit.
  static const lead = Duration(minutes: 15);
  static const retryInterval = Duration(minutes: 2);

  /// First instant at which a credit expiring at [expiresAt] may be spent, or
  /// null when it has already expired.
  static DateTime? spendAt(DateTime? expiresAt, {required DateTime now}) =>
      expiresAt == null || !expiresAt.isAfter(now)
      ? null
      : expiresAt.subtract(lead);

  /// A full quota cannot be reset: the provider refuses and keeps the credit.
  static bool hasUsageToReset(UsageSnapshot snapshot) =>
      snapshot.windows.any((window) => (window.usedPercent ?? 0) > 0);
}
