import 'package:flutter_test/flutter_test.dart';
import 'package:nini_hub/features/accounts/application/account_management.dart';
import 'package:nini_hub/features/accounts/domain/account.dart';
import 'package:nini_hub/features/accounts/domain/account_failure.dart';
import 'package:nini_hub/features/accounts/domain/account_repository.dart';
import 'package:nini_hub/features/profiles/domain/profile.dart';
import 'package:nini_hub/features/profiles/domain/profile_ports.dart';

void main() {
  test(
    'availability sorting and filtering ignore non-operational balances',
    () {
      final snapshot = AccountSnapshot([
        _account(id: 'unlinked', usedPercent: 0, hasAuthFile: false),
        _account(id: 'ready', usedPercent: 40),
        _account(id: 'exhausted', usedPercent: 100),
        _account(id: 'failed', usedPercent: 0, status: AccountUsageState.error),
      ]);
      expect(
        _ids(
          snapshot.visible(
            const AccountQuery(sort: AccountSortMode.availability),
          ),
        ),
        ['ready', 'exhausted', 'failed', 'unlinked'],
      );
      expect(
        _ids(
          snapshot.visible(
            const AccountQuery(status: AccountStatusFilter.ready),
          ),
        ),
        ['ready'],
      );
      expect(
        snapshot.findById('unlinked')!.visibleWindows.single.remainingPercent,
        100,
      );
    },
  );
  test('snapshot preserves search, status, and selection lookup semantics', () {
    final snapshot = AccountSnapshot([
      _account(
        id: 'alpha',
        displayName: 'Alpha',
        status: AccountUsageState.success,
        email: 'alpha@example.com',
      ),
      _account(id: 'beta', displayName: 'Beta'),
      _account(
        id: 'gamma',
        displayName: 'Gamma',
        status: AccountUsageState.error,
      ),
      _account(
        id: 'delta',
        displayName: 'Delta',
        toolKey: 'claude-cli',
        hasAuthFile: false,
      ),
      _account(
        id: 'epsilon',
        displayName: 'Epsilon',
        toolKey: 'claude-cli',
        usedPercent: 10,
      ),
    ]);

    expect(_ids(snapshot.visible(const AccountQuery())), [
      'alpha',
      'beta',
      'delta',
      'epsilon',
      'gamma',
    ]);
    expect(
      _ids(snapshot.visible(const AccountQuery(search: 'ALPHA@EXAMPLE.COM'))),
      ['alpha'],
    );
    expect(_ids(snapshot.visible(const AccountQuery(toolKey: 'claude-cli'))), [
      'delta',
      'epsilon',
    ]);
    expect(_ids(snapshot.visible(const AccountQuery(toolKey: 'codex'))), [
      'alpha',
      'beta',
      'gamma',
    ]);
    expect(
      _ids(
        snapshot.visible(
          const AccountQuery(
            status: AccountStatusFilter.ready,
            toolKey: 'codex',
          ),
        ),
      ),
      isEmpty,
    );
    expect(
      _ids(
        snapshot.visible(const AccountQuery(status: AccountStatusFilter.ready)),
      ),
      ['epsilon'],
    );
    expect(
      _ids(
        snapshot.visible(
          const AccountQuery(status: AccountStatusFilter.queryError),
        ),
      ),
      ['gamma'],
    );
    expect(
      _ids(
        snapshot.visible(
          const AccountQuery(status: AccountStatusFilter.unlinked),
        ),
      ),
      ['delta'],
    );
    expect(snapshot.findById('beta')?.profile.id, 'beta');
    expect(
      () => snapshot.accounts.add(_account(id: 'x', displayName: 'X')),
      throwsUnsupportedError,
    );
  });

  test('snapshot preserves optional-value sort order and tie breakers', () {
    final base = DateTime.utc(2026, 8, 22);
    final snapshot = AccountSnapshot([
      _account(
        id: 'zeta',
        displayName: 'Zeta',
        usedPercent: 80,
        renewalOn: base.add(const Duration(days: 3)),
        resetAt: base.add(const Duration(hours: 4)),
      ),
      _account(
        id: 'alpha',
        displayName: 'Alpha',
        usedPercent: 10,
        resetAt: base.add(const Duration(hours: 2)),
      ),
      _account(
        id: 'mu',
        displayName: 'Mu',
        renewalOn: base.add(const Duration(days: 1)),
      ),
    ]);

    expect(
      _ids(
        snapshot.visible(
          const AccountQuery(sort: AccountSortMode.availability),
        ),
      ),
      ['alpha', 'zeta', 'mu'],
    );
    expect(
      _ids(snapshot.visible(const AccountQuery(sort: AccountSortMode.renewal))),
      ['mu', 'zeta', 'alpha'],
    );
    expect(
      _ids(snapshot.visible(const AccountQuery(sort: AccountSortMode.reset))),
      ['alpha', 'zeta', 'mu'],
    );
  });

  test(
    'antigravity availability, status filter, and reset sort ignore Claude/GPT pool',
    () {
      final base = DateTime.utc(2026, 12, 13, 20);
      final snapshot = AccountSnapshot([
        _agyAccount(
          id: 'beita',
          displayName: 'Beita',
          gemini5hUsed: 0,
          geminiWeeklyUsed: 100,
          geminiResetAt: base.add(const Duration(days: 2)),
          thirdPartyWeeklyUsed: 0,
          thirdPartyResetAt: base.add(const Duration(minutes: 30)),
        ),
        _agyAccount(
          id: 'kawaii',
          displayName: 'Kawaii21',
          gemini5hUsed: 10,
          geminiWeeklyUsed: 55,
          geminiResetAt: base.add(const Duration(hours: 3)),
          thirdPartyWeeklyUsed: 0,
        ),
        _agyAccount(
          id: 'luis',
          displayName: 'Luis',
          gemini5hUsed: 0,
          geminiWeeklyUsed: 99,
          geminiResetAt: base.add(const Duration(hours: 12)),
          thirdPartyWeeklyUsed: 0,
        ),
        _agyAccount(
          id: 'moralinetor',
          displayName: 'Moralinetor',
          gemini5hUsed: 18,
          geminiWeeklyUsed: 26,
          geminiResetAt: base.add(const Duration(hours: 1)),
          thirdPartyWeeklyUsed: 0,
        ),
        _agyAccount(
          id: 'igo',
          displayName: 'Igo',
          gemini5hUsed: 13,
          geminiWeeklyUsed: 96,
          geminiResetAt: base.add(const Duration(hours: 2)),
          thirdPartyWeeklyUsed: 49,
        ),
      ]);

      expect(
        _ids(
          snapshot.visible(
            const AccountQuery(
              toolKey: 'agy-cli',
              sort: AccountSortMode.availability,
            ),
          ),
        ),
        ['moralinetor', 'kawaii', 'igo', 'beita', 'luis'],
      );
      expect(
        _ids(
          snapshot.visible(
            const AccountQuery(
              toolKey: 'agy-cli',
              status: AccountStatusFilter.ready,
              sort: AccountSortMode.availability,
            ),
          ),
        ),
        ['moralinetor', 'kawaii', 'igo'],
      );
      expect(
        _ids(
          snapshot.visible(
            const AccountQuery(
              toolKey: 'agy-cli',
              status: AccountStatusFilter.quotaExhausted,
            ),
          ),
        ),
        ['beita', 'luis'],
      );
      expect(
        _ids(
          snapshot.visible(
            const AccountQuery(toolKey: 'agy-cli', sort: AccountSortMode.reset),
          ),
        ),
        ['moralinetor', 'igo', 'kawaii', 'luis', 'beita'],
      );
    },
  );

  test('load returns the repository order in an immutable snapshot', () async {
    final events = <String>[];
    final stored = [_account(id: 'zeta', displayName: 'Zeta')];
    final repository = _MemoryAccountRepository(events: events, loaded: stored);

    final snapshot = await LoadAccounts(repository: repository)();

    expect(events, ['account.load']);
    expect(snapshot.accounts, stored);
    expect(() => snapshot.accounts.clear(), throwsUnsupportedError);
  });

  test('update validates existence before the first write', () async {
    final fixture = _Fixture(hasStoredAccount: false);

    await expectLater(
      fixture.update(_command()),
      throwsA(
        isA<AccountNotFoundFailure>().having(
          (failure) => failure.profileId,
          'profileId',
          'profile-id',
        ),
      ),
    );
    expect(fixture.events, ['account.find:profile-id']);
  });

  test(
    'update normalizes and preserves display, details, then load order',
    () async {
      final updated = _account(id: 'profile-id', displayName: 'Renamed');
      final fixture = _Fixture(loaded: [updated]);

      final result = await fixture.update(_command(displayName: '  Renamed  '));

      expect(fixture.events, [
        'account.find:profile-id',
        'profile.save:profile-id:Renamed:true',
        'account.save:profile-id',
        'account.load',
      ]);
      expect(result.account, same(updated));
      expect(result.snapshot.findById('profile-id'), same(updated));
      expect(fixture.accounts.saved?.metadata.accountDisplayName, 'Owner');
      expect(fixture.accounts.saved?.metadata.currencyCode, 'BOB');
      expect(fixture.accounts.saved?.costShares, hasLength(1));
      expect(fixture.accounts.saved?.costShares.single.personName, 'Bea');
    },
  );

  test('display failure remains unapplied and stops details', () async {
    final cause = StateError('display failed');
    final fixture = _Fixture(profileSaveError: cause);

    await expectLater(fixture.update(_command()), throwsA(same(cause)));
    expect(fixture.events, [
      'account.find:profile-id',
      'profile.save:profile-id:profile-id:true',
    ]);
  });

  test('details failure reports that display data was already saved', () async {
    final cause = StateError('details failed');
    final fixture = _Fixture(accountSaveError: cause);

    await expectLater(
      fixture.update(_command()),
      throwsA(
        isA<AccountUpdateAppliedFailure>()
            .having(
              (failure) => failure.progress,
              'progress',
              AccountUpdateProgress.displaySaved,
            )
            .having((failure) => failure.cause, 'cause', same(cause)),
      ),
    );
    expect(fixture.events, [
      'account.find:profile-id',
      'profile.save:profile-id:profile-id:true',
      'account.save:profile-id',
    ]);
  });

  test(
    'reload failure reports that account details were already saved',
    () async {
      final cause = StateError('load failed');
      final fixture = _Fixture(accountLoadError: cause);

      await expectLater(
        fixture.update(_command()),
        throwsA(
          isA<AccountUpdateAppliedFailure>()
              .having(
                (failure) => failure.progress,
                'progress',
                AccountUpdateProgress.detailsSaved,
              )
              .having((failure) => failure.cause, 'cause', same(cause)),
        ),
      );
      expect(fixture.events.last, 'account.load');
    },
  );

  test(
    'missing post-save account is a typed details-applied failure',
    () async {
      final fixture = _Fixture(loaded: const []);

      await expectLater(
        fixture.update(_command()),
        throwsA(
          isA<AccountUpdateAppliedFailure>()
              .having(
                (failure) => failure.progress,
                'progress',
                AccountUpdateProgress.detailsSaved,
              )
              .having(
                (failure) => failure.cause,
                'cause',
                isA<AccountUpdateResultNotFoundFailure>(),
              ),
        ),
      );
    },
  );
}

final class _Fixture {
  _Fixture({
    bool hasStoredAccount = true,
    Account? found,
    List<Account>? loaded,
    Object? accountSaveError,
    Object? accountLoadError,
    Object? profileSaveError,
  }) : events = [],
       accounts = _MemoryAccountRepository(
         events: [],
         found: hasStoredAccount ? found ?? _account() : null,
         loaded: loaded ?? [_account()],
         saveError: accountSaveError,
         loadError: accountLoadError,
       ),
       profiles = _MemoryProfileRepository(
         events: [],
         saveError: profileSaveError,
       ) {
    accounts.events = events;
    profiles.events = events;
  }

  final List<String> events;
  final _MemoryAccountRepository accounts;
  final _MemoryProfileRepository profiles;

  Future<UpdateAccountResult> update(UpdateAccountCommand command) =>
      UpdateAccount(accountRepository: accounts, profileRepository: profiles)(
        command,
      );
}

final class _MemoryAccountRepository implements AccountRepository {
  _MemoryAccountRepository({
    required this.events,
    required this.loaded,
    this.found,
    this.saveError,
    this.loadError,
  });

  List<String> events;
  Account? found;
  final List<Account> loaded;
  final Object? saveError;
  final Object? loadError;
  AccountDetails? saved;

  @override
  Future<Account?> findById(String profileId) async {
    events.add('account.find:$profileId');
    return found;
  }

  @override
  Future<List<Account>> loadAll() async {
    events.add('account.load');
    final error = loadError;
    if (error != null) throw error;
    return loaded;
  }

  @override
  Future<void> saveDetails(AccountDetails details) async {
    events.add('account.save:${details.profileId}');
    saved = details;
    final error = saveError;
    if (error != null) throw error;
  }
}

final class _MemoryProfileRepository implements ProfileRepository {
  _MemoryProfileRepository({required this.events, this.saveError});

  List<String> events;
  final Object? saveError;

  @override
  Future<List<Profile>> listAll() async => const [];

  @override
  Future<Profile?> findById(String profileId) async => null;

  @override
  Future<void> saveDisplayData({
    required String profileId,
    required String displayName,
    required bool isFavorite,
  }) async {
    events.add('profile.save:$profileId:$displayName:$isFavorite');
    final error = saveError;
    if (error != null) throw error;
  }
}

UpdateAccountCommand _command({String displayName = '   '}) =>
    UpdateAccountCommand(
      profileId: 'profile-id',
      displayName: displayName,
      isFavorite: true,
      metadata: _editableMetadata(currencyCode: ' bob '),
      costShares: const [
        AccountCostShare(
          id: 'blank',
          personName: '   ',
          expectedAmountMinor: 0,
          paidAmountMinor: 0,
          currencyCode: 'usd',
          paymentStatus: 'pending',
          paidOn: null,
          notes: '',
        ),
        AccountCostShare(
          id: 'bea',
          personName: ' Bea ',
          expectedAmountMinor: 500,
          paidAmountMinor: 250,
          currencyCode: ' bob ',
          paymentStatus: 'partial',
          paidOn: null,
          notes: ' Half ',
        ),
      ],
    );

List<String> _ids(List<Account> accounts) =>
    accounts.map((account) => account.profile.id).toList();

Account _account({
  String id = 'profile-id',
  String displayName = 'Team',
  String toolKey = 'codex',
  AccountUsageState? status,
  String? email,
  bool hasAuthFile = true,
  double? usedPercent,
  DateTime? renewalOn,
  DateTime? resetAt,
}) {
  final now = DateTime.utc(2026, 8, 22);
  final check = status == null && usedPercent == null
      ? null
      : AccountUsageCheck(
          state: status ?? AccountUsageState.success,
          startedAt: now,
          accountEmail: email,
        );
  return Account(
    profile: Profile(
      id: id,
      toolKey: toolKey,
      profileName: id,
      commandName: '$toolKey-$id',
      displayName: displayName,
      profileHome: '/profiles/$id',
      source: ProfileSource.multiCli,
      kind: ProfileKind.full,
      hasAuthFile: hasAuthFile,
      isAvailable: true,
      isFavorite: false,
    ),
    metadata: renewalOn == null
        ? null
        : _metadata(accountEmail: '', nextRenewalOn: renewalOn),
    costShares: const [],
    currentCheck: check,
    currentWindows: usedPercent == null
        ? const []
        : [
            AccountQuotaWindow(
              limitId: id,
              windowType: 'primary',
              usedPercent: usedPercent,
              resetsAt: resetAt,
            ),
          ],
    lastSuccessfulCheck: check?.state == AccountUsageState.success
        ? check
        : null,
    lastSuccessfulWindows: const [],
    resetCredits: null,
  );
}

Account _agyAccount({
  required String id,
  required String displayName,
  required double gemini5hUsed,
  required double geminiWeeklyUsed,
  required double thirdPartyWeeklyUsed,
  DateTime? geminiResetAt,
  DateTime? thirdPartyResetAt,
}) {
  final now = DateTime.utc(2026, 12, 13, 20);
  final check = AccountUsageCheck(
    state: AccountUsageState.success,
    startedAt: now,
  );
  final windows = [
    AccountQuotaWindow(
      limitId: 'antigravity',
      limitName: 'Gemini',
      windowType: 'primary',
      usedPercent: gemini5hUsed,
      windowDurationMinutes: 300,
    ),
    AccountQuotaWindow(
      limitId: 'antigravity',
      limitName: 'Gemini',
      windowType: 'secondary',
      usedPercent: geminiWeeklyUsed,
      windowDurationMinutes: 10080,
      resetsAt: geminiResetAt,
    ),
    AccountQuotaWindow(
      limitId: 'antigravity-3p',
      limitName: 'Claude y GPT',
      windowType: 'primary',
      usedPercent: 0,
      windowDurationMinutes: 300,
      resetsAt: thirdPartyResetAt,
    ),
    AccountQuotaWindow(
      limitId: 'antigravity-3p',
      limitName: 'Claude y GPT',
      windowType: 'secondary',
      usedPercent: thirdPartyWeeklyUsed,
      windowDurationMinutes: 10080,
    ),
  ];
  return Account(
    profile: Profile(
      id: id,
      toolKey: 'agy-cli',
      profileName: id,
      commandName: 'agy-$id',
      displayName: displayName,
      profileHome: '/profiles/$id',
      source: ProfileSource.multiCli,
      kind: ProfileKind.full,
      hasAuthFile: true,
      isAvailable: true,
      isFavorite: false,
    ),
    metadata: null,
    costShares: const [],
    currentCheck: check,
    currentWindows: windows,
    lastSuccessfulCheck: check,
    lastSuccessfulWindows: windows,
    resetCredits: null,
  );
}

AccountMetadata _metadata({
  required String accountEmail,
  String currencyCode = 'USD',
  DateTime? nextRenewalOn,
}) => AccountMetadata(
  accountEmail: accountEmail,
  accountDisplayName: '',
  planName: '',
  notes: '',
  purchasedOn: null,
  nextRenewalOn: nextRenewalOn,
  billingInterval: 'monthly',
  expectedAmountMinor: 0,
  currencyCode: currencyCode,
  autoRenew: true,
  subscriptionStatus: 'active',
  purchasedFrom: '',
  paymentMethodLabel: '',
);

AccountEditableMetadata _editableMetadata({String currencyCode = 'USD'}) =>
    AccountEditableMetadata(
      accountDisplayName: ' Owner ',
      planName: '',
      notes: '',
      purchasedOn: null,
      nextRenewalOn: null,
      billingInterval: 'monthly',
      expectedAmountMinor: 0,
      currencyCode: currencyCode,
      autoRenew: true,
      subscriptionStatus: 'active',
      purchasedFrom: '',
      paymentMethodLabel: '',
    );
