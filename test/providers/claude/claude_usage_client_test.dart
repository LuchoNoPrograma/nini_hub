import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nini_hub/features/profiles/domain/profile.dart';
import 'package:nini_hub/features/usage/domain/usage.dart';
import 'package:nini_hub/providers/claude/claude_usage_client.dart';
import 'package:path/path.dart' as p;

final _now = DateTime.utc(2026, 10, 22, 4);

const _usage = {
  'five_hour': {
    'utilization': 21.0,
    'resets_at': '2026-10-22T06:50:00.234441+00:00',
    'locked_reason': null,
  },
  'seven_day': {
    'utilization': 85.0,
    'resets_at': '2026-10-24T06:00:00.234461+00:00',
    'locked_reason': null,
  },
  'seven_day_opus': null,
  'seven_day_sonnet': {
    'utilization': 40,
    'resets_at': '2026-10-24T06:00:00+00:00',
  },
};

const _profileBody = {
  'account': {'email': 'luis@example.com', 'display_name': 'Luis'},
  'organization': {'organization_type': 'claude_max'},
};

void main() {
  late Directory home;
  late Profile profile;

  setUp(() {
    home = Directory.systemTemp.createTempSync('nini-hub-claude-usage-');
    Directory(p.join(home.path, 'auth')).createSync();
    profile = Profile(
      id: 'luis',
      toolKey: 'claude-cli',
      profileName: 'luis',
      commandName: 'claude-cli-luis',
      displayName: 'Luis',
      profileHome: home.path,
      source: ProfileSource.multiCli,
      kind: ProfileKind.full,
      hasAuthFile: true,
      isAvailable: true,
      isFavorite: false,
    );
  });

  tearDown(() => home.deleteSync(recursive: true));

  void writeCredentials({
    required DateTime expiresAt,
    String? subscriptionType = 'pro',
    String? refreshToken = 'refresh',
    DateTime? refreshExpiresAt,
    String? loginEnded,
  }) {
    File(p.join(home.path, 'auth', '.credentials.json')).writeAsStringSync(
      jsonEncode({
        'claudeAiOauth': {
          'accessToken': 'secret-token',
          'refreshToken': ?refreshToken,
          'expiresAt': expiresAt.millisecondsSinceEpoch,
          'refreshTokenExpiresAt': ?refreshExpiresAt?.millisecondsSinceEpoch,
          'subscriptionType': ?subscriptionType,
          'loginEnded': ?loginEnded,
        },
      }),
    );
  }

  // Claude Code writes a renewed credential into the profile runtime.
  void writeRuntimeCredentials(String token, DateTime expiresAt) {
    final runtime = Directory(p.join(home.path, '.runtime'))
      ..createSync(recursive: true);
    File(p.join(runtime.path, '.credentials.json')).writeAsStringSync(
      jsonEncode({
        'claudeAiOauth': {
          'accessToken': token,
          'refreshToken': 'refresh-2',
          'expiresAt': expiresAt.millisecondsSinceEpoch,
        },
      }),
    );
  }

  ClaudeUsageClient client(
    Map<String, ClaudeHttpResponse> responses, {
    List<Map<String, String>>? sentHeaders,
  }) => ClaudeUsageClient(
    now: () => _now,
    httpGet: (uri, headers, _) async {
      sentHeaders?.add(headers);
      return responses[uri.path] ?? const ClaudeHttpResponse(404, '{}');
    },
  );

  test('maps five-hour and weekly quota like Codex windows', () async {
    writeCredentials(expiresAt: _now.add(const Duration(hours: 1)));
    final headers = <Map<String, String>>[];

    final snapshot = await client({
      '/api/oauth/usage': ClaudeHttpResponse(200, jsonEncode(_usage)),
      '/api/oauth/profile': ClaudeHttpResponse(200, jsonEncode(_profileBody)),
    }, sentHeaders: headers).refresh(profile);

    expect(snapshot.status, UsageRefreshStatus.success);
    expect(snapshot.planType, 'pro');
    expect(snapshot.accountEmail, 'luis@example.com');
    expect(snapshot.rateLimitsReadSucceeded, isTrue);
    expect(
      snapshot.windows.map(
        (w) =>
            (w.limitId, w.windowType, w.windowDurationMinutes, w.usedPercent),
      ),
      [
        ('claude', 'primary', 300, 21.0),
        ('claude', 'secondary', 10080, 85.0),
        ('claude-sonnet', 'secondary', 10080, 40.0),
      ],
    );
    expect(
      snapshot.windows.first.resetsAt,
      DateTime.utc(2026, 10, 22, 6, 50, 0, 234, 441),
    );
    expect(headers.first['Authorization'], 'Bearer secret-token');
    expect(headers.first['anthropic-beta'], 'oauth-2025-04-20');
  });

  test('a one-year token shows only what Claude Code reported', () async {
    // The stored login is expired and must not matter.
    writeCredentials(expiresAt: DateTime.utc(2026));
    File(p.join(home.path, '.oauth-token')).writeAsStringSync('secret-year');
    Directory(p.join(home.path, '.runtime')).createSync();
    var requests = 0;
    final token = ClaudeUsageClient(
      now: () => _now,
      httpGet: (_, _, _) async {
        requests++;
        return const ClaudeHttpResponse(200, '{}');
      },
    );

    final empty = await token.refresh(profile);
    expect(empty.status, UsageRefreshStatus.partial);
    expect(empty.errorCode, UsageSnapshot.longLivedTokenCode);
    expect(empty.windows, isEmpty);

    int seconds(DateTime value) => value.millisecondsSinceEpoch ~/ 1000;
    File(
      p.join(home.path, '.runtime', 'status-line-usage.json'),
    ).writeAsStringSync(
      jsonEncode({
        'observed_at': seconds(_now) - 60,
        'five_hour': {'used_percentage': 90, 'resets_at': seconds(_now) - 1},
        'seven_day': {'used_percentage': 34, 'resets_at': seconds(_now) + 60},
      }),
    );
    final reported = await token.refresh(profile);
    expect(reported.status, UsageRefreshStatus.success);
    // The five-hour window already ended: it is idle, not 90% used.
    expect(reported.windows.first.usedPercent, 0);
    expect(reported.windows.first.resetsAt, isNull);
    expect(reported.windows.last.usedPercent, 34);
    expect(reported.errorMessage, isNot(contains('secret')));
    expect(requests, 0);
  });

  test('a requested read of a one-year token brings newer limits', () async {
    File(p.join(home.path, '.oauth-token')).writeAsStringSync('secret-year');
    Directory(p.join(home.path, '.runtime')).createSync();
    int seconds(DateTime value) => value.millisecondsSinceEpoch ~/ 1000;
    void report(int used) =>
        File(
          p.join(home.path, '.runtime', 'status-line-usage.json'),
        ).writeAsStringSync(
          jsonEncode({
            'observed_at': seconds(_now),
            'five_hour': {
              'used_percentage': used,
              'resets_at': seconds(_now) + 60,
            },
          }),
        );
    report(6);
    String? failure;
    final requested = ClaudeUsageClient(
      now: () => _now,
      requestLimits: (_) async {
        if (failure == null) report(13);
        return failure;
      },
    );

    final updated = await requested.refresh(profile);
    expect(updated.windows.single.usedPercent, 13);
    expect(updated.errorMessage, startsWith('Token de un año · consumo del'));

    failure = 'Claude no respondió a tiempo';
    final stale = await requested.refresh(profile);
    expect(stale.windows.single.usedPercent, 13);
    expect(stale.errorCode, UsageSnapshot.longLivedTokenCode);
    expect(
      stale.errorMessage,
      startsWith('No se actualizó: Claude no respondió a tiempo · consumo del'),
    );
  });

  test('a stored login never spends a message to read its quota', () async {
    writeCredentials(expiresAt: _now.add(const Duration(hours: 1)));
    var requests = 0;
    final snapshot = await ClaudeUsageClient(
      now: () => _now,
      httpGet: (_, _, _) async => ClaudeHttpResponse(200, jsonEncode(_usage)),
      requestLimits: (_) async {
        requests++;
        return null;
      },
    ).refresh(profile);
    expect(snapshot.windows, isNotEmpty);
    expect(requests, 0);
  });

  test('a login Claude Code ended and cleared asks to relink', () async {
    File(p.join(home.path, 'auth', '.credentials.json')).writeAsStringSync(
      jsonEncode({
        'claudeAiOauth': {
          'accessToken': '',
          'refreshToken': '',
          'expiresAt': 0,
          'loginEnded': 'time_limit',
        },
      }),
    );

    final snapshot = await client(const {}).refresh(profile);

    expect(snapshot.status, UsageRefreshStatus.authRequired);
    expect(snapshot.errorCode, 'TOKEN_EXPIRED');
  });

  test(
    'falls back to the organization plan when credentials omit it',
    () async {
      writeCredentials(
        expiresAt: _now.add(const Duration(hours: 1)),
        subscriptionType: null,
      );

      final snapshot = await client({
        '/api/oauth/usage': ClaudeHttpResponse(200, jsonEncode(_usage)),
        '/api/oauth/profile': ClaudeHttpResponse(200, jsonEncode(_profileBody)),
      }).refresh(profile);

      expect(snapshot.planType, 'max');
    },
  );

  test(
    'renewable expired tokens wait for Claude Code without calling Claude',
    () async {
      writeCredentials(expiresAt: _now.subtract(const Duration(minutes: 1)));
      var calls = 0;

      final snapshot = await ClaudeUsageClient(
        now: () => _now,
        httpGet: (_, _, _) async {
          calls++;
          return const ClaudeHttpResponse(200, '{}');
        },
      ).refresh(profile);

      expect(calls, 0);
      expect(snapshot.status, UsageRefreshStatus.unavailable);
      expect(snapshot.errorCode, 'TOKEN_REFRESHABLE');
    },
  );

  test(
    'expired tokens are renewed through Claude Code before reading usage',
    () async {
      writeCredentials(expiresAt: _now.subtract(const Duration(minutes: 1)));
      final renewed = <String>[];
      final headers = <Map<String, String>>[];

      final snapshot = await ClaudeUsageClient(
        now: () => _now,
        renewSession: (profile) async {
          renewed.add(profile.id);
          writeRuntimeCredentials(
            'renewed-token',
            _now.add(const Duration(hours: 8)),
          );
          return const ClaudeSessionRenewalResult(loggedIn: true);
        },
        httpGet: (uri, sent, _) async {
          headers.add(sent);
          return uri.path == '/api/oauth/usage'
              ? ClaudeHttpResponse(200, jsonEncode(_usage))
              : const ClaudeHttpResponse(404, '{}');
        },
      ).refresh(profile);

      expect(renewed, ['luis']);
      expect(snapshot.status, UsageRefreshStatus.success);
      expect(headers.first['Authorization'], 'Bearer renewed-token');
    },
  );

  test(
    'a renewal that leaves the token expired keeps retrying later and surfaces diagnostic',
    () async {
      writeCredentials(expiresAt: _now.subtract(const Duration(minutes: 1)));
      var calls = 0;

      final snapshot = await ClaudeUsageClient(
        now: () => _now,
        renewSession: (_) async => const ClaudeSessionRenewalResult(
          diagnostic: 'código 1: Claude Code binary not found.',
        ),
        httpGet: (_, _, _) async {
          calls++;
          return const ClaudeHttpResponse(200, '{}');
        },
      ).refresh(profile);

      expect(calls, 0);
      expect(snapshot.status, UsageRefreshStatus.unavailable);
      expect(snapshot.errorCode, 'TOKEN_REFRESHABLE');
      expect(snapshot.errorMessage, contains('Claude Code binary not found.'));
    },
  );

  test(
    'a runtime credential cleared without loginEnded asks to relink instead of falling back to stale auth',
    () async {
      writeCredentials(expiresAt: _now.subtract(const Duration(minutes: 1)));
      var calls = 0;

      final snapshot = await ClaudeUsageClient(
        now: () => _now,
        renewSession: (_) async {
          final runtime = Directory(p.join(home.path, '.runtime'))
            ..createSync(recursive: true);
          File(p.join(runtime.path, '.credentials.json')).writeAsStringSync(
            jsonEncode({
              'claudeAiOauth': {
                'accessToken': '',
                'refreshToken': '',
                'expiresAt': 0,
                'scopes': ['user:inference'],
                'subscriptionType': 'pro',
              },
            }),
          );
          return const ClaudeSessionRenewalResult(loggedIn: true);
        },
        httpGet: (_, _, _) async {
          calls++;
          return const ClaudeHttpResponse(200, '{}');
        },
      ).refresh(profile);

      expect(calls, 0);
      expect(snapshot.status, UsageRefreshStatus.authRequired);
      expect(snapshot.errorCode, 'TOKEN_EXPIRED');
    },
  );

  test(
    'a reconciled cleared credential without loginEnded asks to relink without renewing',
    () async {
      File(p.join(home.path, 'auth', '.credentials.json')).writeAsStringSync(
        jsonEncode({
          'claudeAiOauth': {
            'accessToken': '',
            'refreshToken': '',
            'expiresAt': 0,
            'subscriptionType': 'pro',
          },
        }),
      );
      var renewals = 0;

      final snapshot = await ClaudeUsageClient(
        now: () => _now,
        renewSession: (_) async {
          renewals++;
          return const ClaudeSessionRenewalResult(loggedIn: true);
        },
        httpGet: (_, _, _) async => const ClaudeHttpResponse(200, '{}'),
      ).refresh(profile);

      expect(renewals, 0);
      expect(snapshot.status, UsageRefreshStatus.authRequired);
      expect(snapshot.errorCode, 'TOKEN_EXPIRED');
    },
  );

  test(
    'a logged-out regular runtime credential does not fall back to stale auth',
    () async {
      writeCredentials(expiresAt: _now.add(const Duration(hours: 1)));
      final runtime = Directory(p.join(home.path, '.runtime'))..createSync();
      File(p.join(runtime.path, '.credentials.json')).writeAsStringSync('{}');

      final snapshot = await client(const {}).refresh(profile);

      expect(snapshot.status, UsageRefreshStatus.authRequired);
      expect(snapshot.errorCode, 'AUTH_REQUIRED');
    },
  );

  test(
    'isolated profiles prefer root credentials over leftover overlay files',
    () async {
      writeCredentials(expiresAt: _now.subtract(const Duration(hours: 1)));
      File(p.join(home.path, '.credentials.json')).writeAsStringSync(
        jsonEncode({
          'claudeAiOauth': {
            'accessToken': 'isolated-fresh-token',
            'refreshToken': 'refresh-isolated',
            'expiresAt': _now
                .add(const Duration(hours: 8))
                .millisecondsSinceEpoch,
            'subscriptionType': 'pro',
          },
        }),
      );
      final isolatedProfile = Profile(
        id: profile.id,
        toolKey: profile.toolKey,
        profileName: profile.profileName,
        commandName: profile.commandName,
        displayName: profile.displayName,
        profileHome: profile.profileHome,
        source: profile.source,
        kind: ProfileKind.isolated,
        hasAuthFile: true,
        isAvailable: true,
        isFavorite: false,
      );
      final headers = <Map<String, String>>[];

      final snapshot = await client({
        '/api/oauth/usage': ClaudeHttpResponse(200, jsonEncode(_usage)),
      }, sentHeaders: headers).refresh(isolatedProfile);

      expect(snapshot.status, UsageRefreshStatus.success);
      expect(headers.first['Authorization'], 'Bearer isolated-fresh-token');
    },
  );

  test('a renewal that reports no login asks to relink', () async {
    writeCredentials(expiresAt: _now.subtract(const Duration(minutes: 1)));

    final snapshot = await ClaudeUsageClient(
      now: () => _now,
      renewSession: (_) async =>
          const ClaudeSessionRenewalResult(loggedIn: false),
      httpGet: (_, _, _) async => const ClaudeHttpResponse(200, '{}'),
    ).refresh(profile);

    expect(snapshot.status, UsageRefreshStatus.authRequired);
    expect(snapshot.errorCode, 'TOKEN_EXPIRED');
  });

  for (final (name, refreshExpiresAt, loginEnded) in [
    ('an expired refresh token', _now.subtract(const Duration(hours: 1)), null),
    ('a login Claude Code ended', null, 'time_limit'),
  ]) {
    test('$name asks to relink without trying to renew', () async {
      writeCredentials(
        expiresAt: loginEnded == null
            ? _now.subtract(const Duration(minutes: 1))
            : DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        refreshExpiresAt: refreshExpiresAt,
        loginEnded: loginEnded,
      );
      var renewals = 0;

      final snapshot = await ClaudeUsageClient(
        now: () => _now,
        renewSession: (_) async {
          renewals++;
          return const ClaudeSessionRenewalResult(loggedIn: true);
        },
        httpGet: (_, _, _) async => const ClaudeHttpResponse(200, '{}'),
      ).refresh(profile);

      expect(renewals, 0);
      expect(snapshot.status, UsageRefreshStatus.authRequired);
      expect(snapshot.errorCode, 'TOKEN_EXPIRED');
    });
  }

  test(
    'expired tokens without a refresh token are reported without calling Claude',
    () async {
      writeCredentials(
        expiresAt: _now.subtract(const Duration(minutes: 1)),
        refreshToken: null,
      );
      var calls = 0;

      final snapshot = await ClaudeUsageClient(
        now: () => _now,
        httpGet: (_, _, _) async {
          calls++;
          return const ClaudeHttpResponse(200, '{}');
        },
      ).refresh(profile);

      expect(calls, 0);
      expect(snapshot.status, UsageRefreshStatus.authRequired);
      expect(snapshot.errorCode, 'TOKEN_EXPIRED');
    },
  );

  test('rejected tokens ask to relink', () async {
    writeCredentials(expiresAt: _now.add(const Duration(hours: 1)));

    final snapshot = await client({
      '/api/oauth/usage': const ClaudeHttpResponse(401, '{}'),
    }).refresh(profile);

    expect(snapshot.status, UsageRefreshStatus.authRequired);
    expect(snapshot.errorCode, 'TOKEN_INVALIDATED');
  });

  test('empty credential placeholders require linking', () async {
    File(p.join(home.path, 'auth', '.credentials.json')).writeAsStringSync('');

    final snapshot = await client(const {}).refresh(profile);

    expect(snapshot.status, UsageRefreshStatus.authRequired);
    expect(snapshot.errorCode, 'AUTH_REQUIRED');
  });

  test('network failures are reported as such', () async {
    writeCredentials(expiresAt: _now.add(const Duration(hours: 1)));

    final snapshot = await ClaudeUsageClient(
      now: () => _now,
      httpGet: (_, _, _) async =>
          throw const SocketException('Failed host lookup'),
    ).refresh(profile);

    expect(snapshot.status, UsageRefreshStatus.error);
    expect(snapshot.errorCode, 'NETWORK_ERROR');
  });

  test('prefers a credential pending reconciliation in the runtime', () async {
    writeCredentials(expiresAt: _now.subtract(const Duration(hours: 1)));
    final runtime = Directory(p.join(home.path, '.runtime'))..createSync();
    File(p.join(runtime.path, '.credentials.json')).writeAsStringSync(
      jsonEncode({
        'claudeAiOauth': {
          'accessToken': 'fresh-token',
          'expiresAt': _now
              .add(const Duration(hours: 8))
              .millisecondsSinceEpoch,
        },
      }),
    );
    final headers = <Map<String, String>>[];

    final snapshot = await client({
      '/api/oauth/usage': ClaudeHttpResponse(200, jsonEncode(_usage)),
    }, sentHeaders: headers).refresh(profile);

    expect(snapshot.status, UsageRefreshStatus.success);
    expect(headers.first['Authorization'], 'Bearer fresh-token');
  });

  test('a reconciled runtime link is not read twice', () async {
    writeCredentials(expiresAt: _now.add(const Duration(hours: 1)));
    final runtime = Directory(p.join(home.path, '.runtime'))..createSync();
    Link(
      p.join(runtime.path, '.credentials.json'),
    ).createSync(p.join(home.path, 'auth', '.credentials.json'));
    final headers = <Map<String, String>>[];

    await client({
      '/api/oauth/usage': ClaudeHttpResponse(200, jsonEncode(_usage)),
    }, sentHeaders: headers).refresh(profile);

    expect(headers.first['Authorization'], 'Bearer secret-token');
  });

  test('a missing profile endpoint still returns quota', () async {
    writeCredentials(expiresAt: _now.add(const Duration(hours: 1)));

    final snapshot = await client({
      '/api/oauth/usage': ClaudeHttpResponse(200, jsonEncode(_usage)),
    }).refresh(profile);

    expect(snapshot.status, UsageRefreshStatus.success);
    expect(snapshot.accountEmail, isNull);
    expect(snapshot.windows, hasLength(3));
  });
}
