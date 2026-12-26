import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nini_hub/features/accounts/domain/account.dart';
import 'package:nini_hub/features/profiles/domain/profile.dart';
import 'package:nini_hub/features/profiles/domain/profile_ports.dart';
import 'package:nini_hub/features/usage/application/spend_expiring_reset_credits.dart';
import 'package:nini_hub/features/usage/data/serial_usage_operation_gate.dart';
import 'package:nini_hub/features/usage/domain/usage.dart';
import 'package:nini_hub/features/usage/domain/usage_failure.dart';

void main() {
  test('waits until 15 minutes before expiry and then spends it', () async {
    final f = _Fixture();
    expect(f.service.nextAt, _expiry.subtract(const Duration(minutes: 15)));

    f.now = _expiry.subtract(const Duration(minutes: 16));
    await f.service.spendDue();
    expect(f.events, isEmpty);

    f.now = _expiry.subtract(const Duration(minutes: 15));
    await f.service.spendDue();
    expect(f.events, ['read', 'spend:attempt-1:credit-1', 'read', 'sync']);
    expect(f.service.nextAt, isNull);

    f.now = f.now.add(const Duration(minutes: 3));
    await f.service.spendDue();
    expect(f.events, hasLength(4));
  });

  test('a disabled preference or an expired credit sends nothing', () async {
    final f = _Fixture()..enabled = false;
    f.now = _expiry.subtract(const Duration(minutes: 5));
    await f.service.spendDue();
    expect(f.service.nextAt, isNull);

    f
      ..enabled = true
      ..now = _expiry;
    await f.service.spendDue();
    expect(f.service.nextAt, isNull);
    expect(f.events, isEmpty);
  });

  test('a full quota keeps the credit and is checked again', () async {
    final f = _Fixture()..used = 0;
    f.now = _expiry.subtract(const Duration(minutes: 15));
    await f.service.spendDue();
    expect(f.events, ['read', 'sync']);
    expect(f.service.nextAt, f.now.add(const Duration(minutes: 2)));

    f
      ..used = 3
      ..now = f.now.add(const Duration(minutes: 2));
    await f.service.spendDue();
    expect(f.events, contains('spend:attempt-1:credit-1'));
  });

  test('an unknown outcome is retried with the same attempt', () async {
    final f = _Fixture()..failures = 1;
    f.now = _expiry.subtract(const Duration(minutes: 15));
    await f.service.spendDue();
    await f.service.spendDue();
    f.now = f.now.add(const Duration(minutes: 2));
    await f.service.spendDue();

    expect(f.events.where((event) => event.startsWith('spend')), [
      'spend:attempt-1:credit-1',
      'spend:attempt-1:credit-1',
    ]);
    expect(f.service.nextAt, isNull);
  });

  test('a fresh read that no longer offers the credit cancels it', () async {
    final f = _Fixture()..credits = 0;
    f.now = _expiry.subtract(const Duration(minutes: 15));
    await f.service.spendDue();
    expect(f.events, ['read', 'sync']);
    expect(f.service.nextAt, isNull);
  });

  test('a credit that now expires later waits for its own time', () async {
    final f = _Fixture()..expiry = _expiry.add(const Duration(days: 3));
    f.now = _expiry.subtract(const Duration(minutes: 15));
    await f.service.spendDue();
    expect(f.events, ['read', 'sync']);
    expect(f.service.nextAt, f.expiry.subtract(const Duration(minutes: 15)));
  });

  test('a manual use that finishes first is seen by the fresh read', () async {
    final f = _Fixture();
    f.now = _expiry.subtract(const Duration(minutes: 15));
    final release = Completer<void>();
    final manual = f.gate.run('a', () async {
      await release.future;
      f.credits = 0;
    });
    final automatic = f.service.spendDue();
    await Future<void>.delayed(Duration.zero);
    expect(f.events, isEmpty);
    release.complete();
    await Future.wait([manual, automatic]);
    expect(f.events, ['read', 'sync']);
  });

  test('another account operation defers it without a busy loop', () async {
    final f = _Fixture()..blocked = true;
    f.now = _expiry.subtract(const Duration(minutes: 15));
    await f.service.spendDue();
    expect(f.events, isEmpty);
    expect(f.service.nextAt, f.now.add(const Duration(seconds: 30)));
  });

  test('tools without resets are never tracked', () {
    final f = _Fixture(toolKey: 'claude-cli');
    expect(f.service.nextAt, isNull);
  });
}

final _expiry = DateTime.utc(2026, 12, 26, 5);

final class _Fixture implements ProfileRepository {
  _Fixture({String toolKey = 'codex'}) : profile = _profile(toolKey) {
    service = SpendExpiringResetCredits(
      profiles: this,
      gate: gate,
      read: (_) async {
        events.add('read');
        return UsageSnapshot(
          status: UsageRefreshStatus.success,
          startedAt: now,
          completedAt: now,
          rateLimitsReadSucceeded: true,
          windows: [
            UsageQuotaWindow(
              limitId: 'codex',
              windowType: 'secondary',
              usedPercent: used,
            ),
          ],
          resetCredits: credits,
          nextCreditExpiry: credits == 0 ? null : expiry,
          nextCreditId: credits == 0 ? null : 'credit-1',
        );
      },
      spend: (id, {required attemptId, required creditId}) async {
        events.add('spend:$attemptId:$creditId');
        if (failures-- > 0) {
          throw UsageResetCreditFailure(
            profileId: id,
            reason: UsageResetCreditFailureReason.outcomeUnknown,
            detail: 'sin respuesta',
          );
        }
        credits = 0;
        return ResetCreditOutcome.reset;
      },
      newAttemptId: () => 'attempt-${++_attempts}',
      now: () => now,
      isEnabled: () => enabled,
      isBlocked: () => blocked,
      publish: (_, _) {},
      synchronize: () async => events.add('sync'),
      onFailure: (_, error) async => events.add('error:$error'),
    );
    service.replaceAccounts([
      Account(
        profile: profile,
        metadata: null,
        costShares: const [],
        currentCheck: null,
        currentWindows: const [],
        lastSuccessfulCheck: null,
        lastSuccessfulWindows: const [],
        resetCredits: AccountResetCredits(
          availableCount: 1,
          nextExpiresAt: _expiry,
        ),
      ),
    ]);
  }

  final Profile profile;
  final gate = SerialUsageOperationGate();
  final events = <String>[];
  late final SpendExpiringResetCredits service;
  DateTime now = _expiry.subtract(const Duration(hours: 2));
  DateTime expiry = _expiry;
  double used = 40;
  int credits = 1;
  int failures = 0;
  bool enabled = true;
  bool blocked = false;
  int _attempts = 0;

  @override
  Future<Profile?> findById(String id) async => id == 'a' ? profile : null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Profile _profile(String toolKey) => Profile(
  id: 'a',
  toolKey: toolKey,
  profileName: 'a',
  commandName: '$toolKey-a',
  displayName: 'a',
  profileHome: '/profiles/a',
  source: ProfileSource.multiCli,
  kind: ProfileKind.full,
  hasAuthFile: true,
  isAvailable: true,
  isFavorite: false,
);
