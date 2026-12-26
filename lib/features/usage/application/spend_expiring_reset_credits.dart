import 'package:nini_hub/features/accounts/domain/account.dart';
import 'package:nini_hub/features/profiles/domain/profile.dart';
import 'package:nini_hub/features/profiles/domain/profile_ports.dart';
import 'package:nini_hub/features/profiles/domain/profile_provider.dart';
import 'package:nini_hub/features/usage/application/usage_auto_refresh.dart';
import 'package:nini_hub/features/usage/domain/expiring_reset_credit_policy.dart';
import 'package:nini_hub/features/usage/domain/usage.dart';
import 'package:nini_hub/features/usage/domain/usage_failure.dart';
import 'package:nini_hub/features/usage/domain/usage_ports.dart';

typedef SpendResetCredit =
    Future<ResetCreditOutcome> Function(
      String profileId, {
      required String attemptId,
      required String? creditId,
    });

/// Spends quota resets shortly before they expire, so none is lost.
final class SpendExpiringResetCredits {
  SpendExpiringResetCredits({
    required this.profiles,
    required this.gate,
    required this.read,
    required this.spend,
    required this.newAttemptId,
    required this.now,
    required this.isEnabled,
    required this.isBlocked,
    required this.publish,
    required this.synchronize,
    required this.onFailure,
  });

  final ProfileRepository profiles;

  /// Held from the confirming read to the final one. [read] and [spend] must
  /// not take it again.
  final UsageOperationGate gate;
  final Future<UsageSnapshot> Function(Profile) read;
  final SpendResetCredit spend;
  final String Function() newAttemptId;
  final DateTime Function() now;
  final bool Function() isEnabled;
  final bool Function() isBlocked;
  final void Function(String, UsageSnapshot) publish;
  final Future<void> Function() synchronize;
  final Future<void> Function(String?, Object) onFailure;

  final Map<String, _TrackedCredit> _tracked = {};
  bool _checking = false;
  bool _disposed = false;

  DateTime? get nextAt {
    if (_disposed || !isEnabled()) return null;
    DateTime? result;
    for (final entry in _tracked.values) {
      final at = entry.nextAt(_now());
      if (at != null && (result == null || at.isBefore(result))) result = at;
    }
    return result;
  }

  void replaceAccounts(Iterable<Account> accounts) {
    if (_disposed) return;
    final ids = <String>{};
    for (final account in accounts) {
      final profile = account.profile;
      if (!_eligible(profile)) continue;
      ids.add(profile.id);
      final existing = _tracked[profile.id];
      final entry =
          existing != null &&
              UsageAutoRefresh.sameIdentity(existing.profile, profile)
          ? existing
          : _TrackedCredit(profile);
      _tracked[profile.id] = entry;
      final credits = account.resetCredits;
      entry.expect(
        credits == null || credits.availableCount <= 0
            ? null
            : credits.nextExpiresAt?.toUtc(),
      );
    }
    _tracked.removeWhere((id, _) => !ids.contains(id));
  }

  Future<void> spendDue() async {
    if (_disposed || _checking || !isEnabled()) return;
    final due = [
      for (final MapEntry(:key, :value) in _tracked.entries)
        if (_due(value)) key,
    ];
    if (due.isEmpty) return;
    if (isBlocked()) {
      for (final id in due) {
        _tracked[id]?.retryAt = _now().add(const Duration(seconds: 30));
      }
      return;
    }
    _checking = true;
    try {
      final published = await Future.wait(due.map(_spendOne));
      if (!_disposed && published.contains(true)) {
        try {
          await synchronize();
        } catch (error) {
          await _report(null, error);
        }
      }
    } finally {
      _checking = false;
    }
  }

  /// Returns whether a new reading was published.
  Future<bool> _spendOne(String id) => gate.run(id, () async {
    final entry = _tracked[id];
    // Waiting for the gate takes time: everything is checked again.
    if (_disposed || !isEnabled() || entry == null || !_due(entry)) {
      return false;
    }
    entry.retryAt = _now().add(ExpiringResetCreditPolicy.retryInterval);
    if (isBlocked()) return false;
    var published = false;
    try {
      final profile = await profiles.findById(id);
      if (profile == null ||
          !_eligible(profile) ||
          !UsageAutoRefresh.sameIdentity(entry.profile, profile)) {
        return false;
      }
      final snapshot = await _read(profile);
      published = true;
      // An unreadable quota proves nothing; try again until it expires.
      if (!snapshot.rateLimitsReadSucceeded) return published;
      final expiry = snapshot.resetCredits <= 0
          ? null
          : snapshot.nextCreditExpiry?.toUtc();
      entry.expect(expiry);
      final spendAt = ExpiringResetCreditPolicy.spendAt(expiry, now: _now());
      if (spendAt == null ||
          spendAt.isAfter(_now()) ||
          !ExpiringResetCreditPolicy.hasUsageToReset(snapshot) ||
          _disposed ||
          !isEnabled() ||
          isBlocked()) {
        return published;
      }

      // Retries of one credit share the attempt, so it is never spent twice.
      final attemptId = entry.attemptFor(
        snapshot.nextCreditId ?? expiry!.toIso8601String(),
        newAttemptId,
      );
      final outcome = await spend(
        id,
        attemptId: attemptId,
        creditId: snapshot.nextCreditId,
      );
      if (outcome != ResetCreditOutcome.nothingToReset) entry.expect(null);
      final after = await _read(profile);
      if (after.rateLimitsReadSucceeded) {
        entry.expect(
          after.resetCredits <= 0 ? null : after.nextCreditExpiry?.toUtc(),
        );
      }
    } on UsageResetCreditFailure {
      // Already logged with the attempt; retried while the credit lasts.
    } catch (error) {
      if (!_disposed) await _report(id, error);
    }
    return published;
  });

  Future<UsageSnapshot> _read(Profile profile) async {
    UsageSnapshot snapshot;
    try {
      snapshot = await read(profile);
    } on UsageRefreshAppliedFailure catch (failure) {
      // The reading is stored; only its log entry failed.
      snapshot = failure.snapshot;
    }
    if (!_disposed) publish(profile.id, snapshot);
    return snapshot;
  }

  bool _due(_TrackedCredit entry) {
    final at = entry.nextAt(_now());
    return at != null && !at.isAfter(_now());
  }

  DateTime _now() => now().toUtc();

  Future<void> _report(String? id, Object error) async {
    try {
      await onFailure(id, error);
    } catch (_) {
      /* Best-effort activity. */
    }
  }

  void dispose() {
    _disposed = true;
    _tracked.clear();
  }

  static bool _eligible(Profile profile) =>
      UsageAutoRefresh.eligible(profile) &&
      profileProviderOrNull(profile.toolKey)?.supportsResetCredits == true;
}

final class _TrackedCredit {
  _TrackedCredit(this.profile);

  final Profile profile;
  DateTime? expiresAt;
  DateTime? retryAt;
  String? _attemptCredit;
  String? _attemptId;

  /// Keeps [retryAt], so a following credit cannot cause a read loop.
  void expect(DateTime? expiry) => expiresAt = expiry;

  DateTime? nextAt(DateTime now) {
    final at = ExpiringResetCreditPolicy.spendAt(expiresAt, now: now);
    if (at == null) return null;
    final retry = retryAt;
    return retry != null && retry.isAfter(at) ? retry : at;
  }

  String attemptFor(String credit, String Function() create) {
    if (_attemptCredit != credit || _attemptId == null) {
      _attemptCredit = credit;
      _attemptId = create();
    }
    return _attemptId!;
  }
}
